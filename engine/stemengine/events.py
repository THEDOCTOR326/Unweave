"""JSON-lines event stream on stdout, read by the Unweave app.

Every line is one JSON object with an "event" key:
  stage     {"id", "label", "index", "total"}
  progress  {"stage", "fraction"}              fraction of the current stage, 0..1
  stem      {"kind", "path"}                   a stem file is complete and playable
  log       {"message"}
  error     {"message"}
  done      {...}
Anything else the libraries print goes to stderr, never stdout.
"""
import json
import sys
import time

_out = sys.stdout
_state = {"stage": None, "last": 0.0, "last_fraction": -1.0}


def redirect_library_output():
    """Point sys.stdout at stderr so library prints never corrupt the event stream."""
    global _out
    _out = sys.__stdout__
    sys.stdout = sys.stderr


def emit(event, **fields):
    fields["event"] = event
    _out.write(json.dumps(fields) + "\n")
    _out.flush()


def stage(stage_id, label, index, total):
    _state["stage"] = stage_id
    _state["last_fraction"] = -1.0
    emit("stage", id=stage_id, label=label, index=index, total=total)
    progress(0.0, force=True)


def progress(fraction, force=False):
    fraction = max(0.0, min(1.0, float(fraction)))
    now = time.monotonic()
    if not force and (now - _state["last"] < 0.15 or abs(fraction - _state["last_fraction"]) < 0.005):
        return
    _state["last"] = now
    _state["last_fraction"] = fraction
    emit("progress", stage=_state["stage"], fraction=round(fraction, 4))


def log(message):
    emit("log", message=str(message))


class ReportingTqdm:
    """Drop-in stand-in for tqdm that turns iteration into progress events.

    The separator libraries call tqdm(iterable) or tqdm(total=n).update(k).
    Nested or repeated bars are folded into one monotonic fraction per stage.
    """

    def __init__(self, iterable=None, total=None, *args, **kwargs):
        self.iterable = iterable
        if total is None and iterable is not None and hasattr(iterable, "__len__"):
            total = len(iterable)
        self.total = total or 0
        self.n = 0

    def __iter__(self):
        for item in self.iterable:
            yield item
            self.update(1)

    def __len__(self):
        return self.total

    def update(self, n=1):
        self.n += n
        if self.total:
            progress(self.n / self.total)

    def close(self):
        pass

    def refresh(self, *a, **k):
        pass

    def set_description(self, *a, **k):
        pass

    def set_postfix(self, *a, **k):
        pass

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        return False


class _TqdmModule:
    tqdm = ReportingTqdm


def patch_progress_bars():
    """Swap tqdm inside audio-separator for ReportingTqdm."""
    import importlib

    for name in (
        "audio_separator.separator.separator",
        "audio_separator.separator.architectures.mdx_separator",
        "audio_separator.separator.architectures.mdxc_separator",
        "audio_separator.separator.architectures.vr_separator",
    ):
        try:
            mod = importlib.import_module(name)
            mod.tqdm = ReportingTqdm
        except Exception as exc:  # pragma: no cover - library layout changed
            log(f"progress patch skipped for {name}: {exc}")
    try:
        apply = importlib.import_module("audio_separator.separator.uvr_lib_v5.demucs.apply")
        apply.tqdm = _TqdmModule
    except Exception as exc:  # pragma: no cover
        log(f"progress patch skipped for demucs: {exc}")
