"""Stem separation: plans a chain of models for the requested stems and runs it.

Stem tree (only leaves are played by the app; parents are kept for re-splitting):
    mix ─┬─ vocals ─┬─ lead_vocals + backing_vocals      (karaoke model, backing = residual)
         │          └─ male_vocals + female_vocals        (male/female model, female = residual)
         ├─ drums ── kick, snare, toms, hihat, cymbals, drums_rest (DrumSep, rest = residual)
         ├─ bass, guitar, piano
         └─ other ── winds + other                        (woodwind model, other = residual)
`other` is always mix minus every other base stem, so all leaves summed == the original mix.
"""
import json
import os
import time

import numpy as np

from . import audio, events

# Model files (python-audio-separator names). Swappable in one place.
MODELS = {
    "base4": "htdemucs.yaml",
    "base6": "htdemucs_6s.yaml",
    "hifi_vocals": "vocals_mel_band_roformer.ckpt",
    "hifi_instruments": "BS-Roformer-SW.ckpt",
    "karaoke_standard": "UVR_MDXNET_KARA_2.onnx",
    "karaoke_hifi": "mel_band_roformer_karaoke_becruily.ckpt",
    "male_female": "bs_roformer_male_female_by_aufr33_sdr_7.2889.ckpt",
    "drumsep": "MDX23C-DrumSep-aufr33-jarredou.ckpt",
    "winds": "17_HP-Wind_Inst-UVR.pth",
}

INSTRUMENTS = ["drums", "bass", "guitar", "piano"]
KIT = ["kick", "snare", "toms", "hihat", "cymbals", "drums_rest"]
LEAD_BACKING = ["lead_vocals", "backing_vocals"]
MALE_FEMALE = ["male_vocals", "female_vocals"]
ALL_KINDS = ["vocals", "instrumental", *INSTRUMENTS, "other", *LEAD_BACKING, *MALE_FEMALE, *KIT, "winds"]

LABELS = {
    "base": "Splitting the song",
    "hifi_vocals": "Isolating vocals",
    "hifi_instruments": "Splitting instruments",
    "lead_backing": "Separating lead and backing vocals",
    "male_female": "Separating male and female voices",
    "clean_reverb": "Taking out the reverb",
    "clean_noise": "Taking out the noise",
    "clean_crowd": "Taking out the crowd",
    "drumsep": "Splitting the drum kit",
    "winds": "Finding wind instruments",
}


class Plan:
    """Which leaves we will produce and which model runs that takes."""

    def __init__(self, requested, quality):
        req = {k for k in requested if k in ALL_KINDS}
        if not req:
            req = {"vocals", "drums", "bass", "other"}
        self.quality = "hifi" if quality == "hifi" else "standard"
        self.two_stem = req <= {"vocals", "instrumental"}
        self.vocal_split = None
        if req & set(LEAD_BACKING):
            self.vocal_split = "lead_backing"
        elif req & set(MALE_FEMALE):
            self.vocal_split = "male_female"
        self.kit = bool(req & set(KIT))
        self.winds = "winds" in req
        self.instruments = [k for k in INSTRUMENTS if k in req or (k == "drums" and self.kit)]
        # Vocals are always split out: every non-two-stem preset keeps a vocal leaf
        # so "other" never hides a voice.

        leaves = []
        if self.two_stem:
            leaves = ["vocals", "instrumental"]
        else:
            if self.vocal_split == "lead_backing":
                leaves += LEAD_BACKING
            elif self.vocal_split == "male_female":
                leaves += MALE_FEMALE
            else:
                leaves.append("vocals")
            for k in self.instruments:
                if k == "drums" and self.kit:
                    leaves += KIT
                else:
                    leaves.append(k)
            if self.winds:
                leaves.append("winds")
            leaves.append("other")
        self.leaves = leaves

        steps = []
        if self.quality == "standard":
            needs6 = any(k in self.instruments for k in ("guitar", "piano"))
            steps.append(("base", MODELS["base6" if needs6 else "base4"]))
        else:
            steps.append(("hifi_vocals", MODELS["hifi_vocals"]))
            if not self.two_stem and self.instruments:
                steps.append(("hifi_instruments", MODELS["hifi_instruments"]))
        if self.vocal_split == "lead_backing":
            key = "karaoke_hifi" if self.quality == "hifi" else "karaoke_standard"
            steps.append(("lead_backing", MODELS[key]))
        elif self.vocal_split == "male_female":
            steps.append(("male_female", MODELS["male_female"]))
        if self.kit:
            steps.append(("drumsep", MODELS["drumsep"]))
        if self.winds:
            steps.append(("winds", MODELS["winds"]))
        self.steps = steps

    def to_json(self):
        return {"quality": self.quality, "leaves": self.leaves, "steps": [{"id": s, "model": m} for s, m in self.steps]}


def _pick(outputs, *names, exclude=()):
    """Find a model output by (partial, case-insensitive) stem name."""
    norm = {k.lower().strip("() "): v for k, v in outputs.items()}
    for name in names:
        for key, value in norm.items():
            if name in key and not any(x in key for x in exclude):
                return value
    return None


class Runner:
    def __init__(self, model_dir, total_steps):
        events.patch_progress_bars()
        from audio_separator.separator import Separator

        os.makedirs(model_dir, exist_ok=True)
        self.Separator = Separator
        self.model_dir = model_dir
        self.sep = None
        self.total = total_steps * 2
        self.index = 0

    def _separator(self):
        if self.sep is None:
            import logging

            Separator = self.Separator
            Separator.check_ffmpeg_installed = lambda self: None  # we never use ffmpeg: numpy in, numpy out
            self.sep = Separator(
                log_level=logging.WARNING,
                model_file_dir=self.model_dir,
                output_dir=self.model_dir,
                normalization_threshold=1.0,  # inputs are pre-scaled below, so this never triggers
                amplification_threshold=0.0,
                demucs_params={"segment_size": "Default", "shifts": 1, "overlap": 0.25, "segments_enabled": True},
            )
        return self.sep

    def run(self, step_id, model, mix):
        sep = self._separator()
        self.index += 1
        events.stage(f"{step_id}:prepare", f"Getting ready: {LABELS[step_id].lower()}", self.index, self.total)
        sep.load_model(model_filename=model)
        self.index += 1
        events.stage(step_id, LABELS[step_id], self.index, self.total)
        t0 = time.monotonic()
        # Keep peaks well under the library's normaliser so stems keep exact amplitudes,
        # then undo the scaling (residual stems depend on it).
        peak = float(np.abs(mix).max()) or 1.0
        gain = 0.5 / peak if peak > 0.5 else 1.0
        out = sep.separate_numpy(mix * gain, audio.SR)
        out = {k: np.asarray(v, dtype=np.float32) / gain for k, v in out.items()}
        events.progress(1.0, force=True)
        events.log(f"{model}: {time.monotonic() - t0:.1f}s, outputs {list(out.keys())}")
        n = mix.shape[0]
        return {k: audio.match_length(np.asarray(v, dtype=np.float32), n) for k, v in out.items()}


def separate(input_path, out_dir, requested, quality, model_dir, reuse=False):
    plan = Plan(requested, quality)
    os.makedirs(out_dir, exist_ok=True)
    manifest_path = os.path.join(out_dir, "manifest.json")
    previous = {}
    if reuse and os.path.exists(manifest_path):
        with open(manifest_path) as fh:
            previous = json.load(fh)

    def path(kind):
        return os.path.join(out_dir, f"{kind}.wav")

    def have(kind):
        return os.path.exists(path(kind))

    def save(kind, data, leaf=True):
        audio.write(path(kind), data)
        if leaf:
            events.emit("stem", kind=kind, path=path(kind))

    mix = audio.read(input_path)
    n = mix.shape[0]

    # Reuse a previous base split when it already has every base stem we need at this quality or better.
    base_needed = ["vocals"] + (["instrumental"] if plan.two_stem else plan.instruments)
    prev_ok = previous.get("quality") == plan.quality or previous.get("quality") == "hifi"
    reuse_base = bool(previous) and prev_ok and all(have(k) for k in base_needed) and set(
        previous.get("base", [])
    ) >= set(base_needed)
    steps = [s for s in plan.steps if not (reuse_base and s[0] in ("base", "hifi_vocals", "hifi_instruments"))]
    # With the base reused, vocal and drum sub-splits that already exist are skipped too: their parent
    # stems are the same files. Winds always run again: they split "other", which changes with the instruments.
    done_leaves = set(previous.get("leaves", [])) if reuse else set()
    skip = {"lead_backing": LEAD_BACKING, "male_female": MALE_FEMALE, "drumsep": KIT}
    steps = [s for s in steps if not (reuse_base and s[0] in skip and set(skip[s[0]]) <= done_leaves and all(have(k) for k in skip[s[0]]))]
    events.emit("plan", **plan.to_json(), reuse_base=reuse_base, steps_to_run=[s[0] for s in steps])

    runner = Runner(model_dir, max(1, len(steps)))
    stems = {}

    # ---- base split -------------------------------------------------------
    if reuse_base:
        for k in base_needed:
            stems[k] = audio.match_length(audio.read(path(k)), n)
    else:
        for step_id, model in steps:
            if step_id == "base":
                out = runner.run(step_id, model, mix)
                stems["vocals"] = _pick(out, "vocal")
                for k in plan.instruments:
                    stems[k] = _pick(out, k)
            elif step_id == "hifi_vocals":
                out = runner.run(step_id, model, mix)
                stems["vocals"] = _pick(out, "vocal", exclude=("no ", "instrument"))
            elif step_id == "hifi_instruments":
                inst = mix - stems["vocals"]
                out = runner.run(step_id, model, inst)
                for k in plan.instruments:
                    stems[k] = _pick(out, k)
        missing = [k for k in base_needed if k != "instrumental" and stems.get(k) is None]
        if missing:
            raise RuntimeError(f"model did not return stems: {missing}")

    vocals = stems["vocals"]
    if plan.two_stem:
        save("vocals", vocals)
        save("instrumental", mix - vocals)
    else:
        # vocals leaf now, unless it will be split further
        save("vocals", vocals, leaf=plan.vocal_split is None)
        for k in plan.instruments:
            save(k, stems[k], leaf=not (k == "drums" and plan.kit))
        other_all = mix - vocals - sum((stems[k] for k in plan.instruments), np.zeros_like(mix))
        save("other_all" if plan.winds else "other", other_all, leaf=not plan.winds)

        # ---- sub-splits ---------------------------------------------------
        for step_id, model in steps:
            if step_id == "lead_backing":
                out = runner.run(step_id, model, vocals)
                lead = _pick(out, "vocal", "lead", "karaoke", exclude=("instrument", "no ", "backing"))
                if lead is None:
                    lead = list(out.values())[0]
                save("lead_vocals", lead)
                save("backing_vocals", vocals - lead)
            elif step_id == "male_female":
                out = runner.run(step_id, model, vocals)
                male = _pick(out, "male", exclude=("female",))
                if male is None:
                    male = list(out.values())[0]
                save("male_vocals", male)
                save("female_vocals", vocals - male)
            elif step_id == "drumsep":
                drums = stems["drums"]
                out = runner.run(step_id, model, drums)
                parts = {
                    "kick": _pick(out, "kick"),
                    "snare": _pick(out, "snare"),
                    "toms": _pick(out, "tom"),
                    "hihat": _pick(out, "hh", "hihat", "hi-hat"),
                }
                ride, crash = _pick(out, "ride"), _pick(out, "crash")
                cym = [x for x in (ride, crash, _pick(out, "cymbal")) if x is not None]
                parts["cymbals"] = sum(cym) if cym else np.zeros_like(drums)
                for k, v in parts.items():
                    save(k, v if v is not None else np.zeros_like(drums))
                save("drums_rest", drums - sum(v for v in parts.values() if v is not None))
            elif step_id == "winds":
                out = runner.run(step_id, model, other_all)
                winds = _pick(out, "woodwind", "wind", exclude=("no ",))
                if winds is None:
                    winds = np.zeros_like(other_all)
                save("winds", winds)
                save("other", other_all - winds)

    # Only this choice's parts: parts kept from an earlier split would overlap them and play twice.
    leaves = [k for k in plan.leaves if have(k)]
    manifest = {
        "quality": plan.quality if not reuse_base else previous.get("quality", plan.quality),
        "base": base_needed if not reuse_base else sorted(set(previous.get("base", [])) | set(base_needed)),
        "leaves": leaves,
        "models": dict(plan.steps),
        "frames": int(n),
        "sample_rate": audio.SR,
    }
    with open(manifest_path + ".part", "w") as fh:
        json.dump(manifest, fh, indent=1)
    os.replace(manifest_path + ".part", manifest_path)
    events.emit("done", leaves=leaves, manifest=manifest_path)
    return manifest
