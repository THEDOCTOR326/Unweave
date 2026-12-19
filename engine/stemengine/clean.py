"""Clean up one part: take out reverb, background noise, crowd noise, or bleed from other instruments.

Writes the cleaned audio to --out. The app keeps the untouched part next to it so the
clean-up can be undone.
"""
import os

from . import audio, events
from .separate import MODELS, Runner, _pick

# what -> (model file, output to keep, output to exclude when matching, stage label)
CLEANERS = {
    "reverb": ("dereverb_mel_band_roformer_anvuew_sdr_19.1729.ckpt", "noreverb", (), "Taking out the reverb"),
    "noise": ("denoise_mel_band_roformer_aufr33_sdr_27.9959.ckpt", "dry", (), "Taking out the noise"),
    "crowd": ("mel_band_roformer_crowd_aufr33_viperx_sdr_8.7144.ckpt", "other", ("crowd",), "Taking out the crowd"),
}

# Bleed: run the part through a model made for that instrument and keep only that instrument.
# part -> (model key in separate.MODELS, output names to keep, outputs to exclude when matching)
VOICE = ("hifi_vocals", ("vocals",), ("instrument", "no vocals", "other"))
BLEED = {
    "vocals": VOICE, "lead_vocals": VOICE, "backing_vocals": VOICE,
    "male_vocals": VOICE, "female_vocals": VOICE,
    "bass": ("hifi_instruments", ("bass",), ()),
    "drums": ("hifi_instruments", ("drums",), ()),
    "guitar": ("hifi_instruments", ("guitar",), ()),
    "piano": ("hifi_instruments", ("piano",), ()),
    "winds": ("winds", ("wind",), ("no wind", "no_wind")),
    "kick": ("drumsep", ("kick",), ()),
    "snare": ("drumsep", ("snare",), ()),
    "toms": ("drumsep", ("tom",), ()),
    "hihat": ("drumsep", ("hh", "hihat", "hi-hat"), ()),
    "cymbals": ("drumsep", ("ride", "crash", "cymbal"), ()),
}


def clean(input_path, what, out_path, models_dir, part=None):
    data = audio.read(input_path)
    if what == "bleed":
        if part not in BLEED:
            raise ValueError(f"no bleed model for '{part}' (parts: {', '.join(sorted(BLEED))})")
        key, keep_names, exclude = BLEED[part]
        model = MODELS[key]
        out = Runner(models_dir, 2).run(key, model, data)
        if part == "cymbals":  # ride and crash come out separately
            found = [v for k, v in out.items() if any(n in k.lower() for n in keep_names)]
            kept = sum(found) if found else None
        else:
            kept = _pick(out, *keep_names, exclude=exclude)
        if kept is None:
            raise RuntimeError(f"{model} gave {list(out)}; expected an output named like {keep_names}")
    elif what in CLEANERS:
        model, keep, exclude, _ = CLEANERS[what]
        out = Runner(models_dir, 1).run(f"clean_{what}", model, data)
        kept = _pick(out, keep, exclude=exclude)
        if kept is None:
            raise RuntimeError(f"{model} gave {list(out)}; expected an output named like '{keep}'")
    else:
        raise ValueError(f"unknown clean-up '{what}' (use reverb, noise, crowd or bleed)")
    os.makedirs(os.path.dirname(os.path.abspath(out_path)), exist_ok=True)
    audio.write(out_path, audio.match_length(kept, len(data)))
    events.emit("done", cleaned=out_path, what=what, model=model)
    return out_path
