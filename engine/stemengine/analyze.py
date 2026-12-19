"""Beat, downbeat, tempo, meter, key, chords and sections.

Chords and key are computed on the *harmonic* stems (bass + guitar + piano + other + winds),
never on drums or vocals, when those stems exist. That is the main accuracy fix over analysing
the full mix.
"""
import json
import os

import numpy as np

from . import audio, events

NOTES_SHARP = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
NOTES_FLAT = ["C", "Db", "D", "Eb", "E", "F", "Gb", "G", "Ab", "A", "Bb", "B"]
FLAT_KEYS = {"F", "Bb", "Eb", "Ab", "Db", "Gb", "Dm", "Gm", "Cm", "Fm", "Bbm", "Ebm"}

# quality -> (intervals with weights, suffix, prior)
QUALITIES = {
    "maj": ({0: 1.0, 4: 1.0, 7: 0.8}, "", 0.0),
    "min": ({0: 1.0, 3: 1.0, 7: 0.8}, "m", 0.0),
    # 4-note chords must clearly beat the triad: dense mixes otherwise read as 7ths everywhere
    "7": ({0: 1.0, 4: 0.9, 7: 0.7, 10: 0.8}, "7", -0.08),
    "maj7": ({0: 1.0, 4: 0.9, 7: 0.7, 11: 0.8}, "maj7", -0.09),
    "m7": ({0: 1.0, 3: 0.9, 7: 0.7, 10: 0.8}, "m7", -0.08),
    "dim": ({0: 1.0, 3: 1.0, 6: 1.0}, "dim", -0.08),
    "sus4": ({0: 1.0, 5: 1.0, 7: 0.8}, "sus4", -0.07),
    "sus2": ({0: 1.0, 2: 1.0, 7: 0.8}, "sus2", -0.07),
    "aug": ({0: 1.0, 4: 1.0, 8: 1.0}, "aug", -0.1),
}

# Krumhansl-Kessler key profiles
KK_MAJOR = np.array([6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88])
KK_MINOR = np.array([6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17])

HARMONIC_KINDS = ["bass", "guitar", "piano", "other", "winds", "instrumental"]
NON_HARMONIC = {"vocals", "lead_vocals", "backing_vocals", "male_vocals", "female_vocals", "drums",
                "kick", "snare", "toms", "hihat", "cymbals", "drums_rest"}

SR_A = 22050
HOP = 512


def _load_stems(stems_dir):
    if not stems_dir or not os.path.isdir(stems_dir):
        return {}, []
    manifest = {}
    mpath = os.path.join(stems_dir, "manifest.json")
    if os.path.exists(mpath):
        with open(mpath) as fh:
            manifest = json.load(fh)
    leaves = manifest.get("leaves") or [f[:-4] for f in os.listdir(stems_dir) if f.endswith(".wav")]
    return manifest, leaves


def _mono22(data):
    import librosa

    return librosa.resample(audio.mono(data), orig_sr=audio.SR, target_sr=SR_A).astype(np.float32)


def beats_and_downbeats(mix):
    """Returns (beats, downbeats, method)."""
    try:
        import torch
        from beat_this.inference import Audio2Beats

        device = "mps" if torch.backends.mps.is_available() else "cpu"
        try:
            a2b = Audio2Beats(checkpoint_path="final0", device=device, dbn=False)
            beats, downbeats = a2b(audio.mono(mix), audio.SR)
        except Exception as exc:  # MPS op gaps fall back to CPU
            events.log(f"beat_this on {device} failed ({exc}); retrying on cpu")
            a2b = Audio2Beats(checkpoint_path="final0", device="cpu", dbn=False)
            beats, downbeats = a2b(audio.mono(mix), audio.SR)
        beats = np.asarray(beats, dtype=float)
        downbeats = np.asarray(downbeats, dtype=float)
        if len(beats) >= 4:
            return beats, downbeats, "beat_this"
    except Exception as exc:
        events.log(f"beat_this unavailable ({exc}); using librosa")
    import librosa

    y = _mono22(mix)
    _, frames = librosa.beat.beat_track(y=y, sr=SR_A, hop_length=HOP)
    beats = librosa.frames_to_time(frames, sr=SR_A, hop_length=HOP)
    downbeats = beats[::4]
    return beats, downbeats, "librosa"


def tempo_and_meter(beats, downbeats):
    if len(beats) < 2:
        return 120.0, 4
    ibi = np.diff(beats)
    bpm = 60.0 / float(np.median(ibi))
    counts = []
    for a, b in zip(downbeats[:-1], downbeats[1:]):
        counts.append(int(np.sum((beats >= a - 0.03) & (beats < b - 0.03))))
    counts = [c for c in counts if 2 <= c <= 7]
    meter = int(np.bincount(counts).argmax()) if counts else 4
    return round(bpm, 1), meter


def harmonic_signal(mix, stems_dir, leaves):
    used = [k for k in leaves if k in HARMONIC_KINDS and os.path.exists(os.path.join(stems_dir, f"{k}.wav"))]
    if used:
        total = None
        for k in used:
            d = audio.match_length(audio.read(os.path.join(stems_dir, f"{k}.wav")), mix.shape[0])
            total = d if total is None else total + d
        bass = None
        if "bass" in used:
            bass = audio.match_length(audio.read(os.path.join(stems_dir, "bass.wav")), mix.shape[0])
        return total, bass, used
    import librosa

    y = audio.mono(mix)
    harm = librosa.effects.harmonic(y)
    return np.stack([harm, harm], axis=1), None, ["mix(hpss)"]


def detect_key(chroma_mean):
    best = (-2.0, 0, "major")
    for mode, prof in (("major", KK_MAJOR), ("minor", KK_MINOR)):
        for r in range(12):
            c = np.corrcoef(chroma_mean, np.roll(prof, r))[0, 1]
            if c > best[0]:
                best = (c, r, mode)
    conf, root, mode = best
    return {"tonic": NOTES_SHARP[root], "root": root, "mode": mode, "confidence": round(float(conf), 3)}


def _note_names(key):
    name = key["tonic"] if key["mode"] == "major" else key["tonic"] + "m"
    flat_name = NOTES_FLAT[key["root"]] + ("" if key["mode"] == "major" else "m")
    return NOTES_FLAT if (name in FLAT_KEYS or flat_name in FLAT_KEYS) else NOTES_SHARP


def detect_chords(harm, bass, beats, duration, key):
    import librosa

    y = _mono22(harm)
    chroma = librosa.feature.chroma_cqt(y=y, sr=SR_A, hop_length=HOP, bins_per_octave=36)
    if bass is not None:
        yb = _mono22(bass)
        bchroma = librosa.feature.chroma_cqt(y=yb, sr=SR_A, hop_length=HOP, fmin=librosa.note_to_hz("E1"), n_octaves=3)
    else:
        bchroma = librosa.feature.chroma_cqt(y=y, sr=SR_A, hop_length=HOP, fmin=librosa.note_to_hz("E1"), n_octaves=2)
    rms = librosa.feature.rms(y=y, hop_length=HOP)[0]
    n = chroma.shape[1]
    # beat grid (plus song start/end) as frame indices
    grid_t = np.concatenate([[0.0], beats[beats < duration], [duration]])
    grid_t = np.unique(np.round(grid_t, 3))
    frames = np.clip(librosa.time_to_frames(grid_t, sr=SR_A, hop_length=HOP), 0, n)
    frames = np.unique(frames)
    seg_chroma = librosa.util.sync(chroma, frames, aggregate=np.median)
    seg_bass = librosa.util.sync(bchroma, frames, aggregate=np.median)
    seg_rms = librosa.util.sync(rms[None, :], frames, aggregate=np.mean)[0]
    seg_times = librosa.frames_to_time(frames, sr=SR_A, hop_length=HOP)
    if seg_times[0] > 0:
        seg_times = np.concatenate([[0.0], seg_times])
    S = seg_chroma.shape[1]
    seg_times = seg_times[: S + 1] if len(seg_times) >= S + 1 else np.concatenate([seg_times, [duration]])

    # templates
    states = []
    for q, (iv, suffix, prior) in QUALITIES.items():
        for r in range(12):
            t = np.zeros(12)
            for i, w in iv.items():
                t[(r + i) % 12] = w
            states.append((r, q, suffix, t / np.linalg.norm(t), prior))
    K = len(states) + 1  # + "N" (no chord)
    emis = np.zeros((K, S))
    # "no chord" where it is quiet: absolute floor or far below the song's typical level (fades, tails)
    silence = max(np.percentile(seg_rms, 10) * 1.5, 0.2 * float(np.median(seg_rms))) + 1e-6
    for s in range(S):
        c = seg_chroma[:, s]
        c = c / (np.linalg.norm(c) + 1e-9)
        b = seg_bass[:, s]
        broot = int(np.argmax(b)) if b.max() > 0.3 else -1
        for i, (r, q, _, t, prior) in enumerate(states):
            score = float(np.dot(c, t)) + prior
            if r == broot:
                score += 0.12
            emis[i, s] = score
        emis[K - 1, s] = 0.55 if seg_rms[s] < silence else 0.0
    # Edges: a sliver before the first beat or after the last one is usually a pickup noise or a
    # decaying tail. If it is short and quieter than half the song's level, call it "no chord".
    beat_len = float(np.median(np.diff(beats))) if len(beats) > 1 else 0.5
    med_rms = float(np.median(seg_rms)) + 1e-9
    for s in (0, S - 1):
        t0 = float(seg_times[s]) if s < len(seg_times) else 0.0
        t1 = float(seg_times[s + 1]) if s + 1 < len(seg_times) else duration
        if (t1 - t0) < 1.2 * beat_len and seg_rms[s] < 0.5 * med_rms:
            emis[K - 1, s] = 2.0
    # Viterbi in log space (stay bias keeps chords from flickering)
    beta = 18.0
    logE = beta * emis
    logE -= logE.max(axis=0, keepdims=True)
    stay, move = np.log(0.80), np.log(0.20 / (K - 1))
    dp = logE[:, 0].copy()
    back = np.zeros((K, S), dtype=np.int32)
    for s in range(1, S):
        best_prev = int(np.argmax(dp))
        cand_move = dp[best_prev] + move
        cand_stay = dp + stay
        choose_stay = cand_stay >= cand_move
        back[:, s] = np.where(choose_stay, np.arange(K), best_prev)
        dp = np.where(choose_stay, cand_stay, cand_move) + logE[:, s]
    path = np.zeros(S, dtype=np.int32)
    path[-1] = int(np.argmax(dp))
    for s in range(S - 1, 0, -1):
        path[s - 1] = back[path[s], s]

    names = _note_names(key)
    chords = []
    for s in range(S):
        st = path[s]
        if st == K - 1:
            label, root, quality = "N", None, None
        else:
            r, q, suffix, _, _ = states[st]
            label, root, quality = names[r] + suffix, r, q
        t0, t1 = float(seg_times[s]), float(seg_times[s + 1]) if s + 1 < len(seg_times) else duration
        if chords and chords[-1]["label"] == label:
            chords[-1]["end"] = round(t1, 3)
        else:
            chords.append({"start": round(t0, 3), "end": round(t1, 3), "label": label, "root": root, "quality": quality})
    return chords, seg_chroma


def detect_sections(mix, beats, downbeats, duration):
    """Bar-level self-similarity: novelty peaks on the phrase grid give boundaries; aligned
    recurrence groups repeats; the loudest repeated group is the chorus. Labels are a best guess
    and the app lets the player rename them."""
    import librosa

    sr, hop = SR_A, HOP
    y = _mono22(mix)
    downbeats = np.asarray(downbeats, dtype=float)
    if len(downbeats) < 8:
        return [{"start": 0.0, "end": round(duration, 3), "label": "Song"}]
    chroma = librosa.feature.chroma_cqt(y=y, sr=sr, hop_length=hop)
    mfcc = librosa.feature.mfcc(y=y, sr=sr, hop_length=hop, n_mfcc=13)[1:]
    rms = librosa.feature.rms(y=y, hop_length=hop)
    edges = np.concatenate([downbeats, [duration]])
    fr = np.clip(librosa.time_to_frames(edges, sr=sr, hop_length=hop), 0, chroma.shape[1])
    nb = len(downbeats)
    def agg(F):
        return np.stack([F[:, fr[i]:max(fr[i + 1], fr[i] + 1)].mean(axis=1) for i in range(nb)], axis=1)
    C, M, R = agg(chroma), agg(mfcc), agg(rms)[0]
    C = C / (np.linalg.norm(C, axis=0, keepdims=True) + 1e-9)
    Mz = (M - M.mean(1, keepdims=True)) / (M.std(1, keepdims=True) + 1e-9)
    Cz = (C - C.mean(1, keepdims=True)) / (C.std(1, keepdims=True) + 1e-9)
    X = np.vstack([Cz * 1.0, Mz * 0.8])
    X = X / (np.linalg.norm(X, axis=0, keepdims=True) + 1e-9)
    S = X.T @ X
    # path enhancement: average along diagonals over 4 bars
    L = 4
    Sp = np.zeros_like(S)
    cnt = np.zeros_like(S)
    for k in range(L):
        Sp[: nb - k, : nb - k] += S[k:, k:]
        cnt[: nb - k, : nb - k] += 1
    Sp /= np.maximum(cnt, 1)
    # novelty: checkerboard kernel, half-width 4 bars
    w = 4
    g = np.exp(-0.5 * (np.linspace(-1.5, 1.5, 2 * w)) ** 2)
    G = np.outer(g, g)
    sign = np.ones((2 * w, 2 * w)); sign[:w, w:] = -1; sign[w:, :w] = -1
    K = G * sign
    pad = np.pad(S, w, mode="edge")
    nov = np.array([np.sum(pad[i:i + 2 * w, i:i + 2 * w] * K) for i in range(nb)])
    nov = np.maximum(nov, 0)
    target = int(np.clip(round(duration / 20.0), 2, 12))
    # phrase grid: most sections start on a 4-bar boundary; favour the best-supported phase
    phase = int(np.argmax([nov[p::4].sum() for p in range(4)]))
    bias = np.array([1.0 if (i - phase) % 4 == 0 else (0.85 if (i - phase) % 2 == 0 else 0.6) for i in range(nb)])
    nov = nov * bias
    cand = [i for i in range(4, nb - 3) if nov[i] >= nov[max(0, i - 2):i + 3].max() and nov[i] > 0]
    cand.sort(key=lambda i: -nov[i])
    bounds = []
    for i in cand:
        if all(abs(i - b) >= 4 for b in bounds):
            bounds.append(i)
        if len(bounds) >= target - 1:
            break
    bounds = [0] + sorted(bounds) + [nb]
    segs = [(bounds[i], bounds[i + 1]) for i in range(len(bounds) - 1)]
    # segment similarity: best aligned diagonal mean of path-enhanced SSM
    def sim(a, b):
        (a0, a1), (b0, b1) = a, b
        n = min(a1 - a0, b1 - b0)
        best = -1
        for off in range(0, max(1, abs((a1 - a0) - (b1 - b0)) + 1)):
            if (a1 - a0) >= (b1 - b0):
                d = np.mean([S[a0 + off + t, b0 + t] for t in range(n)])
            else:
                d = np.mean([S[a0 + t, b0 + off + t] for t in range(n)])
            best = max(best, d)
        return best
    n = len(segs)
    Sim = np.array([[sim(segs[i], segs[j]) if i != j else 1.0 for j in range(n)] for i in range(n)])
    off = Sim[~np.eye(n, dtype=bool)] if n > 1 else np.array([0.0])
    thr = float(np.clip(np.percentile(off, 75), 0.3, 0.6))
    letters = [-1] * n
    nxt = 0
    for i in range(n):
        if letters[i] >= 0:
            continue
        letters[i] = nxt
        for j in range(i + 1, n):
            if letters[j] < 0 and Sim[i, j] > thr and (segs[j][1] - segs[j][0]) >= 2:
                letters[j] = nxt
        nxt += 1
    # neighbours that sound the same are one longer section
    ms, ml = [segs[0]], [letters[0]]
    for sg, l in zip(segs[1:], letters[1:]):
        if l == ml[-1]:
            ms[-1] = (ms[-1][0], sg[1])
        else:
            ms.append(sg); ml.append(l)
    segs, n = ms, len(ms)
    uniq = {l: i for i, l in enumerate(dict.fromkeys(ml))}
    letters = [uniq[l] for l in ml]
    energy = [float(R[a:b].mean()) for a, b in segs]
    counts = np.bincount(letters)
    rep = [l for l in range(len(counts)) if counts[l] >= 2]
    names = {}
    if rep:
        ch = max(rep, key=lambda l: np.mean([e for e, x in zip(energy, letters) if x == l]))
        names[ch] = "Chorus"
        rest = [l for l in rep if l != ch]
        if rest:
            names[max(rest, key=lambda l: counts[l])] = "Verse"
    out, seen, chorus_seen, parts, bridge_used = [], {}, False, {}, False
    for i, ((a, b), l) in enumerate(zip(segs, letters)):
        t0 = 0.0 if a == 0 else float(downbeats[a]); t1 = duration if b >= nb else float(downbeats[b])
        if n >= 3 and i == 0 and l not in names and t1 - t0 < 25:
            lab = "Intro"
        elif n >= 3 and i == n - 1 and l not in names and t1 - t0 < 30:
            lab = "Outro"
        else:
            if l in names: base = names[l]
            elif counts[l] == 1 and chorus_seen and not bridge_used and i < n - 1:
                base = "Bridge"; bridge_used = True
            else:
                parts.setdefault(l, chr(65 + len(parts))); base = f"Part {parts[l]}"
            chorus_seen = chorus_seen or base == "Chorus"
            seen[base] = seen.get(base, 0) + 1
            lab = f"{base} {seen[base]}" if counts[l] > 1 else base
        out.append({"start": round(t0, 3), "end": round(t1, 3), "label": lab})
    return out


def analyze(input_path, stems_dir, out_path):
    total = 4
    events.stage("beats", "Listening for the beat", 1, total)
    mix = audio.read(input_path)
    duration = mix.shape[0] / audio.SR
    beats, downbeats, method = beats_and_downbeats(mix)
    bpm, meter = tempo_and_meter(beats, downbeats)
    events.progress(1.0, force=True)

    events.stage("key", "Finding the key", 2, total)
    manifest, leaves = _load_stems(stems_dir)
    harm, bass, used = harmonic_signal(mix, stems_dir, leaves)
    import librosa

    chroma_full = librosa.feature.chroma_cqt(y=_mono22(harm), sr=SR_A, hop_length=HOP * 4)
    key = detect_key(chroma_full.mean(axis=1))
    events.progress(1.0, force=True)

    events.stage("chords", "Working out the chords", 3, total)
    chords, _ = detect_chords(harm, bass, beats, duration, key)
    events.progress(1.0, force=True)

    events.stage("sections", "Finding the song's sections", 4, total)
    try:
        sections = detect_sections(mix, beats, downbeats, duration)
    except Exception as exc:
        events.log(f"sections failed: {exc}")
        sections = [{"start": 0.0, "end": round(duration, 3), "label": "Song"}]
    events.progress(1.0, force=True)

    result = {
        "version": 1,
        "duration": round(duration, 3),
        "bpm": bpm,
        "beatsPerBar": meter,
        "beats": [round(float(b), 4) for b in beats],
        "downbeats": [round(float(b), 4) for b in downbeats],
        "beatMethod": method,
        "key": key,
        "chords": chords,
        "sections": sections,
        "harmonicSources": used,
    }
    tmp = out_path + ".part"
    with open(tmp, "w") as fh:
        json.dump(result, fh)
    os.replace(tmp, out_path)
    events.emit("done", analysis=out_path, bpm=bpm, key=f"{key['tonic']} {key['mode']}", chords=len(chords))
    return result
