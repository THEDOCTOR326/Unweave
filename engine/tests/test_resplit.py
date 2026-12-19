"""Splitting a song again with another choice must give exactly the new parts, adding up to the song.

    engine/.venv/bin/python engine/tests/test_resplit.py

No models run: a stand-in returns fixed shares of its input under the names the real models use.
"""
import io
import os
import sys
import tempfile

import numpy as np

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
from stemengine import audio, events  # noqa: E402
from stemengine import separate as sep  # noqa: E402

events._out = io.StringIO()  # keep the engine's event lines out of the test output

OUTPUTS = {  # step -> {output name: share of that step's input}
    "base": {"vocals": .3, "drums": .2, "bass": .1, "guitar": .1, "piano": .1, "other": .2},
    "hifi_vocals": {"vocals": .3, "instrumental": .7},
    "hifi_instruments": {"drums": .3, "bass": .2, "guitar": .2, "piano": .1, "other": .2},
    "lead_backing": {"vocals": .6, "instrumental": .4},
    "male_female": {"male": .5, "female": .5},
    "drumsep": {"kick": .2, "snare": .2, "toms": .1, "hh": .1, "ride": .1, "crash": .1},
    "winds": {"woodwinds": .4, "no woodwinds": .6},
}
ran = []


class FakeRunner:
    def __init__(self, model_dir, total_steps):
        pass

    def run(self, step_id, model, mix):
        ran.append(step_id)
        return {name: mix * share for name, share in OUTPUTS[step_id].items()}


sep.Runner = FakeRunner

TWO = ["vocals", "instrumental"]
FOUR = ["vocals", "drums", "bass", "other"]
SIX = ["vocals", "drums", "bass", "guitar", "piano", "other"]
BAND = ["lead_vocals", "backing_vocals", "kick", "snare", "toms", "hihat", "cymbals", "drums_rest",
        "bass", "guitar", "piano", "winds", "other"]


def resplit(first, then, quality="standard"):
    """Splits a short noise 'song' with `first` (Quick), then again with `then`, as the app does.
    Returns the parts the player gets, how far their sum is from the song, and the steps of the second run."""
    with tempfile.TemporaryDirectory() as d:
        song, stems = os.path.join(d, "song.wav"), os.path.join(d, "stems")
        mix = np.random.default_rng(1).uniform(-.5, .5, (4410, 2)).astype(np.float32)
        audio.write(song, mix)
        sep.separate(song, stems, first, "standard", d)
        ran.clear()
        leaves = sep.separate(song, stems, then, quality, d, reuse=True)["leaves"]
        total = sum(audio.read(os.path.join(stems, f"{k}.wav")) for k in leaves)
        return set(leaves), float(np.abs(total - mix).max()), list(ran)


def test_two_then_four():
    leaves, err, _ = resplit(TWO, FOUR)
    assert leaves == set(FOUR) and err < 1e-5, (sorted(leaves), err)


def test_six_then_four():
    leaves, err, _ = resplit(SIX, FOUR)
    assert leaves == set(FOUR) and err < 1e-5, (sorted(leaves), err)


def test_band_then_two():
    leaves, err, _ = resplit(BAND, TWO)
    assert leaves == set(TWO) and err < 1e-5, (sorted(leaves), err)


def test_band_then_fewer_instruments_with_winds():
    want = ["vocals", "drums", "bass", "winds", "other"]
    leaves, err, _ = resplit(BAND, want)
    assert leaves == set(want) and err < 1e-5, (sorted(leaves), err)


def test_quick_then_studio_redoes_every_split():
    leaves, err, steps = resplit(BAND, BAND, quality="hifi")
    assert {"lead_backing", "drumsep", "winds"} <= set(steps) and err < 1e-5, (steps, err)


def test_adding_a_vocal_split_reuses_the_base():  # the time-saver must keep working
    want = ["lead_vocals", "backing_vocals", "drums", "bass", "other"]
    leaves, err, steps = resplit(FOUR, want)
    assert steps == ["lead_backing"] and leaves == set(want) and err < 1e-5, (steps, sorted(leaves), err)


if __name__ == "__main__":
    failed = 0
    for name, test in [(k, v) for k, v in globals().items() if k.startswith("test_")]:
        try:
            test()
            print("ok  ", name)
        except AssertionError as e:
            failed += 1
            print("FAIL", name, e)
    sys.exit(1 if failed else 0)
