"""Build an original, copyright-free test song: drums + bass + piano chords + a spoken voice.

    python tests/make_test_song.py OUT_DIR

Writes OUT_DIR/test_song.wav (44.1k stereo float) plus the true parts (truth_*.wav) so the
separation and analysis can be checked against ground truth. Known facts: 100 BPM, 4/4,
key of C major, chords C | Am | F | G repeated (one bar each).
"""
import os
import subprocess
import sys

import numpy as np
import soundfile as sf

SR = 44100
BPM = 100.0
BEAT = 60.0 / BPM
BARS = 16
DUR = BARS * 4 * BEAT + 1.0
N = int(DUR * SR)
rng = np.random.default_rng(7)


def env(n, a=0.005, d=0.3):
    t = np.arange(n) / SR
    e = np.minimum(1, t / a) * np.exp(-t / d)
    return e


def add(buf, start, sig):
    i = int(start * SR)
    j = min(len(buf), i + len(sig))
    buf[i:j] += sig[: j - i]


def note_hz(midi):
    return 440.0 * 2 ** ((midi - 69) / 12)


def kick():
    n = int(0.35 * SR)
    t = np.arange(n) / SR
    f = 50 + 90 * np.exp(-t * 30)
    return 0.9 * np.sin(2 * np.pi * np.cumsum(f) / SR) * env(n, 0.001, 0.12)


def snare():
    n = int(0.25 * SR)
    t = np.arange(n) / SR
    return (0.45 * rng.standard_normal(n) * env(n, 0.001, 0.07) + 0.3 * np.sin(2 * np.pi * 190 * t) * env(n, 0.001, 0.05))


def hat():
    n = int(0.06 * SR)
    x = rng.standard_normal(n)
    x = np.diff(np.concatenate([[0], x]))  # crude high-pass
    return 0.15 * x * env(n, 0.0005, 0.02)


def tone(midi, dur, harmonics=(1, 0.5, 0.25, 0.12), decay=0.8):
    n = int(dur * SR)
    t = np.arange(n) / SR
    f = note_hz(midi)
    s = sum(a * np.sin(2 * np.pi * f * (k + 1) * t) for k, a in enumerate(harmonics))
    return s * env(n, 0.004, decay)


drums = np.zeros(N)
bass = np.zeros(N)
piano = np.zeros(N)
CHORDS = [(48, [60, 64, 67]), (45, [57, 60, 64]), (41, [57, 60, 65]), (43, [55, 59, 62])]  # C Am F G
t0 = 0.5
for bar in range(BARS):
    root, triad = CHORDS[bar % 4]
    for beat in range(4):
        t = t0 + (bar * 4 + beat) * BEAT
        if beat in (0, 2):
            add(drums, t, kick())
        if beat in (1, 3):
            add(drums, t, snare())
        add(drums, t, hat())
        add(drums, t + BEAT / 2, hat())
        add(bass, t, 0.5 * tone(root - 12 + 12, BEAT * 0.95, (1, 0.35, 0.1), 0.5))
    for m in triad:
        add(piano, t0 + bar * 4 * BEAT, 0.22 * tone(m, 4 * BEAT, (1, 0.4, 0.2, 0.1, 0.05), 1.6))
        add(piano, t0 + (bar * 4 + 2) * BEAT, 0.16 * tone(m, 2 * BEAT, (1, 0.4, 0.2, 0.1, 0.05), 1.0))

out_dir = sys.argv[1] if len(sys.argv) > 1 else "."
os.makedirs(out_dir, exist_ok=True)
voice = np.zeros(N)
aiff = os.path.join(out_dir, "voice.aiff")
text = (
    "Every morning I walk down to the river. The water keeps on moving, and so do I. "
    "Hold the line, hold the line, the night is almost over. "
    "Every evening I come back to the river. The lights are dancing slowly, and so am I. "
    "Hold the line, hold the line, the night is almost over."
)
try:
    subprocess.run(["say", "-r", "150", "-o", aiff, text], check=True)
    v, vsr = sf.read(aiff, dtype="float32")
    if v.ndim > 1:
        v = v.mean(axis=1)
    if vsr != SR:
        import librosa

        v = librosa.resample(v, orig_sr=vsr, target_sr=SR)
    v = 0.5 * v / (np.abs(v).max() + 1e-9)
    add(voice, t0 + 8 * BEAT, v)
except Exception as exc:  # pragma: no cover
    print("no voice:", exc)

parts = {"drums": drums, "bass": bass, "piano": piano, "vocals": voice}
mix = sum(parts.values())
peak = np.abs(mix).max()
scale = 0.9 / peak
for k, v in parts.items():
    sf.write(os.path.join(out_dir, f"truth_{k}.wav"), np.stack([v * scale] * 2, axis=1).astype(np.float32), SR, subtype="FLOAT")
sf.write(os.path.join(out_dir, "test_song.wav"), np.stack([mix * scale] * 2, axis=1).astype(np.float32), SR, subtype="FLOAT")
print(f"wrote {out_dir}/test_song.wav  {DUR:.1f}s  100 BPM  C major  C|Am|F|G")
