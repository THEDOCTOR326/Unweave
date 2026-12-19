"""Turn separated parts into MIDI.

Pitched parts (bass, guitar, piano, voices, winds) are transcribed with basic-pitch (Spotify,
Apache-2.0), running its bundled ONNX model. Drum parts are read hit by hit and written on the
General MIDI drum channel; because the kit is already split into kick, snare, toms, hi-hat and
cymbals, each part maps to its own note. A combined drums part is split by frequency band.
"""
import os
import warnings

import numpy as np

from . import audio, events

# part -> (GM program, one note at a time?, lowest Hz, highest Hz)
PITCHED = {
    "bass": (33, True, 30.0, 500.0),
    "guitar": (25, False, 70.0, 1500.0),
    "piano": (0, False, 27.0, 4200.0),
    "winds": (65, False, 100.0, 2000.0),
    "vocals": (53, True, 70.0, 1300.0),
    "lead_vocals": (53, True, 70.0, 1300.0),
    "male_vocals": (53, True, 70.0, 700.0),
    "female_vocals": (53, True, 140.0, 1300.0),
    "backing_vocals": (52, False, 70.0, 1300.0),
    "other": (0, False, 30.0, 4200.0),
    "instrumental": (0, False, 30.0, 4200.0),
}
DRUM_PARTS = ("kick", "snare", "toms", "hihat", "cymbals", "drums")
# General MIDI drum notes
KICK, SNARE, HAT_CLOSED, HAT_OPEN, CRASH, RIDE = 36, 38, 42, 46, 49, 51
TOMS = (50, 47, 43)  # high, mid, low

SR = audio.SR
HOP = 256


def _mono(x):
    return x.mean(axis=1) if x.ndim == 2 else x


# ---------- pitched parts ----------

def _one_at_a_time(notes, prefer_low):
    """Keeps one note sounding at a time: a new note cuts the one before it, unless it is a
    much quieter ghost (or, for bass, a harmonic above a note that started together with it)."""
    notes = sorted(notes, key=lambda n: (n[0], n[2]))
    out = []
    for n in notes:
        if out and n[0] < out[-1][1]:
            prev = out[-1]
            together = n[0] - prev[0] < 0.05
            if together and prefer_low:
                if n[2] < prev[2]:
                    out[-1] = n
                continue
            if n[3] < 0.6 * prev[3] and not together:
                continue
            if together:
                if n[3] > prev[3]:
                    out[-1] = n
                continue
            out[-1] = (prev[0], n[0], prev[2], prev[3])
        out.append(n)
    return [n for n in out if n[1] - n[0] >= 0.04]


OVERTONES = (12, 19, 24, 28)  # octave, octave + fifth, two octaves, two octaves + third


def _drop_overtones(notes, together=0.05, ratio=0.7):
    """Drops a note that is an overtone of a lower note starting with it and is clearly quieter.
    A real octave doubling is played about as loud as the note below, so it stays."""
    keep = []
    for n in notes:
        ghost = any(
            m is not n and n[2] - m[2] in OVERTONES and abs(n[0] - m[0]) < together and n[3] < ratio * m[3]
            for m in notes
        )
        if not ghost:
            keep.append(n)
    return keep


def pitched_notes(path, part):
    from basic_pitch import ICASSP_2022_MODEL_PATH
    from basic_pitch.inference import predict

    program, mono, fmin, fmax = PITCHED.get(part, PITCHED["other"])
    with warnings.catch_warnings():
        warnings.simplefilter("ignore")
        _, _, raw = predict(
            path, ICASSP_2022_MODEL_PATH,
            onset_threshold=0.5, frame_threshold=0.3,
            minimum_note_length=90.0 if part == "bass" else 110.0,
            minimum_frequency=fmin, maximum_frequency=fmax,
            multiple_pitch_bends=False, melodia_trick=True,
        )
    notes = [(float(s), float(e), int(p), float(a)) for s, e, p, a, _ in raw]
    notes = _drop_overtones(notes)
    if mono:
        notes = _one_at_a_time(notes, prefer_low=(part == "bass"))
    return program, notes


# ---------- drum parts ----------

def _hits(x, fmin=None, fmax=None, sensitivity=1.0):
    """Hit times and loudness for one drum sound, from onset strength in a frequency band."""
    import librosa

    S = np.abs(librosa.stft(x, n_fft=1024, hop_length=HOP))
    freqs = librosa.fft_frequencies(sr=SR, n_fft=1024)
    band = np.ones_like(freqs, dtype=bool)
    if fmin:
        band &= freqs >= fmin
    if fmax:
        band &= freqs <= fmax
    S = S[band]
    if S.size == 0 or S.max() <= 0:
        return np.array([]), np.array([])
    # Rise in the band's total energy. Per-bin change would count a kick or tom whose pitch
    # falls as it rings as many hits, since its energy keeps moving into new bins.
    total = np.log1p(100.0 * S.sum(axis=0) / S.sum(axis=0).max())
    env = np.maximum(0.0, np.diff(total, prepend=total[0]))
    if env.max() <= 0:
        return np.array([]), np.array([])
    env = env / env.max()
    frames = librosa.onset.onset_detect(
        onset_envelope=env, sr=SR, hop_length=HOP, backtrack=False, units="frames",
        pre_max=3, post_max=3, pre_avg=10, post_avg=10, delta=0.07 / sensitivity, wait=4,
    )
    if len(frames) == 0:
        return np.array([]), np.array([])
    # A real hit's rise is a fair share of the strong hits' rise; ringing, bleed and wobble
    # in a tail make only small bumps. A quarter still keeps soft ghost notes.
    strong = np.percentile(env[frames], 90)
    frames = frames[env[frames] >= 0.25 * strong / sensitivity]
    if len(frames) == 0:
        return np.array([]), np.array([])
    # loudness: band energy just after each hit
    energy = S.sum(axis=0)
    peaks = np.array([energy[f:f + 6].max() for f in frames])
    keep = peaks >= 0.06 * peaks.max()  # skip bleed and tails far below the real hits
    frames, peaks = frames[keep], peaks[keep]
    return librosa.frames_to_time(frames, sr=SR, hop_length=HOP), peaks / peaks.max()


def _velocity(level):
    return int(np.clip(round(40 + 87 * np.sqrt(level)), 1, 127))


def split_kit(drums, models_dir):
    """Splits a combined drums part into kick, snare, toms, hi-hat and cymbals with the same
    model separation uses, so each sound can be read on its own."""
    from .separate import MODELS, Runner, _pick

    out = Runner(models_dir, 2).run("drumsep", MODELS["drumsep"], drums)
    parts = {"kick": _pick(out, "kick"), "snare": _pick(out, "snare"), "toms": _pick(out, "tom"),
             "hihat": _pick(out, "hh", "hihat", "hi-hat")}
    cym = [x for x in (_pick(out, "ride"), _pick(out, "crash"), _pick(out, "cymbal")) if x is not None]
    if cym:
        parts["cymbals"] = sum(cym)
    return {k: v for k, v in parts.items() if v is not None}


def drum_notes(parts):
    """parts: {name: stereo or mono samples}. Returns [(start, end, note, velocity)]."""
    import librosa

    mono = {name: _mono(data) for name, data in parts.items()}
    kit_peak = max((float(np.abs(x).max()) for x in mono.values()), default=0.0)
    if kit_peak <= 0:
        return []
    out = []
    for name, x in mono.items():
        if np.sqrt(np.mean(x ** 2)) < 1e-4:
            continue
        if name == "kick":
            t, v = _hits(x, fmax=200)
            out += [(s, s + 0.1, KICK, _velocity(l)) for s, l in zip(t, v)]
        elif name == "snare":
            t, v = _hits(x, fmin=150, fmax=8000)
            out += [(s, s + 0.1, SNARE, _velocity(l)) for s, l in zip(t, v)]
        elif name == "toms":
            t, v = _hits(x, fmin=60, fmax=1500)
            if len(t):
                pitch = []
                for s in t:
                    seg = x[int(s * SR): int(s * SR) + int(0.15 * SR)]
                    f0 = librosa.yin(seg, fmin=50, fmax=500, sr=SR, frame_length=2048) if len(seg) >= 2048 else [np.nan]
                    pitch.append(np.nanmedian(f0))
                pitch = np.nan_to_num(np.array(pitch), nan=np.nanmedian(pitch) if np.isfinite(pitch).any() else 100)
                cuts = np.quantile(pitch, [1 / 3, 2 / 3]) if len(set(np.round(pitch))) > 2 else [np.inf, np.inf]
                for s, l, p in zip(t, v, pitch):
                    note = TOMS[0] if p > cuts[1] else TOMS[1] if p > cuts[0] else TOMS[2]
                    out.append((s, s + 0.1, note, _velocity(l)))
        elif name == "hihat":
            t, v = _hits(x, fmin=5000)
            for s, l in zip(t, v):
                a, b, c = int(s * SR), int((s + 0.02) * SR), int((s + 0.12) * SR)
                head = np.sqrt(np.mean(x[a:b] ** 2) + 1e-12)
                tail = np.sqrt(np.mean(x[b:c] ** 2) + 1e-12) if c <= len(x) else 0
                out.append((s, s + 0.1, HAT_OPEN if tail > 0.45 * head else HAT_CLOSED, _velocity(l)))
        elif name == "cymbals":
            t, v = _hits(x, fmin=3000)
            ride = len(t) > 3 and np.median(np.diff(t)) < 0.45
            out += [(s, s + 0.3, RIDE if ride else CRASH, _velocity(l)) for s, l in zip(t, v)]
    # A split part also holds a little of the other drums. A hit far quieter than the loudest
    # hit in the kit (24 dB down) is that leak, not playing; a real tom fill is far louder.
    floor = kit_peak * 10 ** (-24 / 20)
    source = {KICK: "kick", SNARE: "snare", HAT_CLOSED: "hihat", HAT_OPEN: "hihat", CRASH: "cymbals", RIDE: "cymbals"}
    source.update({t: "toms" for t in TOMS})
    kept = []
    for s, e, note, vel in out:
        x = mono[source[note]]
        a = int(s * SR)
        if np.abs(x[max(0, a - 256): a + int(0.08 * SR)]).max(initial=0.0) >= floor:
            kept.append((s, e, note, vel))
    return sorted(kept)


# ---------- writing ----------

def write_midi(out_path, tracks, bpm):
    """tracks: [(name, program, is_drum, [(start, end, pitch, velocity 1-127)])]"""
    import pretty_midi

    pm = pretty_midi.PrettyMIDI(initial_tempo=float(bpm) if bpm and bpm > 0 else 120.0)
    for name, program, is_drum, notes in tracks:
        inst = pretty_midi.Instrument(program=program, is_drum=is_drum, name=name)
        for s, e, p, v in notes:
            inst.notes.append(pretty_midi.Note(velocity=int(v), pitch=int(p), start=float(s), end=float(max(e, s + 0.03))))
        pm.instruments.append(inst)
    os.makedirs(os.path.dirname(os.path.abspath(out_path)), exist_ok=True)
    pm.write(out_path)


TITLES = {"kick": "Kick", "snare": "Snare", "toms": "Toms", "hihat": "Hi-hat", "cymbals": "Cymbals", "drums": "Drums"}


def to_midi(inputs, out_path, bpm=None, models_dir=None):
    """inputs: [(part, path)]. Pitched parts each get a track; drum parts share one drum track.
    A combined drums part is split into the kit first (needs models_dir)."""
    pitched = [(k, p) for k, p in inputs if k not in DRUM_PARTS]
    drum_paths = {k: p for k, p in inputs if k in DRUM_PARTS}
    whole_kit = "drums" in drum_paths and len(drum_paths) == 1
    total = len(pitched) + (1 if drum_paths else 0) + (2 if whole_kit else 0)
    tracks, count, i = [], 0, 0
    for part, path in pitched:
        i += 1
        events.stage(f"midi:{part}", f"Writing out the notes ({part.replace('_', ' ')})", i, total)
        program, notes = pitched_notes(path, part)
        tracks.append((part.replace("_", " ").title(), program, False,
                       [(s, e, p, _velocity(min(1.0, a))) for s, e, p, a in notes]))
        count += len(notes)
        events.progress(1.0, force=True)
    if drum_paths:
        if whole_kit:
            if not models_dir:
                raise ValueError("splitting the drums needs --models")
            drums = split_kit(audio.read(drum_paths["drums"]), models_dir)
            i += 2
        else:
            drums = {k: audio.read(p) for k, p in drum_paths.items() if k != "drums"}
        i += 1
        events.stage("midi:drums", "Writing out the drum hits", i, total)
        notes = drum_notes(drums)
        tracks.append(("Drums", 0, True, notes))
        count += len(notes)
        events.progress(1.0, force=True)
    write_midi(out_path, tracks, bpm)
    events.emit("done", midi=out_path, notes=count)
    return out_path
