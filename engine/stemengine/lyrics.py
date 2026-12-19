"""Lyrics transcription of the isolated vocal stem with word timings (mlx-whisper, on-device)."""
import json
import os

from . import audio, events

DEFAULT_MODEL = "mlx-community/whisper-large-v3-turbo"


def transcribe(input_path, out_path, language=None, model=DEFAULT_MODEL):
    events.stage("lyrics:prepare", "Getting the lyrics model ready", 1, 2)
    import mlx_whisper

    # Decode here (16 kHz mono float32): mlx-whisper would otherwise shell out to ffmpeg,
    # which a plain Mac does not have.
    import librosa
    import numpy as np

    data = audio.read(input_path)
    samples = librosa.resample(audio.mono(data), orig_sr=audio.SR, target_sr=16000).astype(np.float32)
    events.progress(1.0, force=True)
    events.stage("lyrics", "Writing down the lyrics", 2, 2)
    result = mlx_whisper.transcribe(
        samples,
        path_or_hf_repo=model,
        word_timestamps=True,
        language=language,
        condition_on_previous_text=False,
        no_speech_threshold=0.5,
        hallucination_silence_threshold=1.0,
        verbose=None,
    )
    # Whisper invents lines ("Thank you.") over silence. The input is the isolated vocal, so a
    # line whose span is far quieter than the sung lines is dropped.
    def span_rms(t0, t1):
        a, b = int(t0 * 16000), max(int(t1 * 16000), int(t0 * 16000) + 1)
        seg = samples[a:b]
        return float(np.sqrt(np.mean(seg ** 2))) if len(seg) else 0.0

    segs = [sg for sg in result.get("segments", []) if sg.get("text", "").strip()]
    levels = [span_rms(sg["start"], sg["end"]) for sg in segs]
    floor = 0.15 * float(np.median(levels)) if levels else 0.0
    lines = []
    for seg, level in zip(segs, levels):
        text = seg.get("text", "").strip()
        if seg.get("no_speech_prob", 0) > 0.8 or level < floor:
            continue
        words = [
            {"start": round(w["start"], 3), "end": round(w["end"], 3), "text": w["word"].strip()}
            for w in seg.get("words", [])
            if w.get("word", "").strip()
        ]
        lines.append({"start": round(seg["start"], 3), "end": round(seg["end"], 3), "text": text, "words": words})
    out = {"version": 1, "language": result.get("language"), "model": model, "edited": False, "lines": lines}
    tmp = out_path + ".part"
    with open(tmp, "w") as fh:
        json.dump(out, fh, ensure_ascii=False)
    os.replace(tmp, out_path)
    events.progress(1.0, force=True)
    events.emit("done", lyrics=out_path, lines=len(lines), language=out["language"])
    return out
