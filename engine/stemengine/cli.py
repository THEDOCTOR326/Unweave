"""Unweave engine CLI.  python -m stemengine <command> ...   (events: JSON lines on stdout)"""
import argparse
import os
import sys
import traceback

from . import events

DEFAULT_MODELS = os.path.expanduser("~/Library/Application Support/Unweave/Models")


def main(argv=None):
    events.redirect_library_output()
    p = argparse.ArgumentParser(prog="stemengine")
    sub = p.add_subparsers(dest="cmd", required=True)

    s = sub.add_parser("separate")
    s.add_argument("--input", required=True)
    s.add_argument("--out", required=True)
    s.add_argument("--stems", default="vocals,drums,bass,other")
    s.add_argument("--quality", choices=["standard", "hifi"], default="standard")
    s.add_argument("--models", default=DEFAULT_MODELS)
    s.add_argument("--reuse", action="store_true")

    a = sub.add_parser("analyze")
    a.add_argument("--input", required=True)
    a.add_argument("--stems", default=None)
    a.add_argument("--out", required=True)

    l = sub.add_parser("lyrics")
    l.add_argument("--input", required=True)
    l.add_argument("--out", required=True)
    l.add_argument("--language", default=None)

    c = sub.add_parser("clean")
    c.add_argument("--input", required=True)
    c.add_argument("--what", choices=["reverb", "noise", "crowd", "bleed"], required=True)
    c.add_argument("--part", default=None, help="the part being cleaned (needed for bleed)")
    c.add_argument("--out", required=True)
    c.add_argument("--models", default=DEFAULT_MODELS)

    m = sub.add_parser("midi")
    m.add_argument("--input", action="append", required=True, help="part=path, repeat for several parts")
    m.add_argument("--out", required=True)
    m.add_argument("--bpm", type=float, default=None)
    m.add_argument("--models", default=DEFAULT_MODELS)

    e = sub.add_parser("encode")
    e.add_argument("--input", required=True)
    e.add_argument("--out", required=True)
    e.add_argument("--bitrate", type=int, default=320)
    e.add_argument("--title", default=None)

    f = sub.add_parser("fetch", help="download a YouTube video's best audio")
    f.add_argument("--url", required=True)
    f.add_argument("--out", required=True)

    sub.add_parser("doctor")

    args = p.parse_args(argv)
    try:
        if args.cmd == "separate":
            from .separate import separate

            separate(args.input, args.out, args.stems.split(","), args.quality, args.models, reuse=args.reuse)
        elif args.cmd == "analyze":
            from .analyze import analyze

            analyze(args.input, args.stems, args.out)
        elif args.cmd == "lyrics":
            from .lyrics import transcribe

            transcribe(args.input, args.out, language=args.language)
        elif args.cmd == "clean":
            from .clean import clean

            clean(args.input, args.what, args.out, args.models, args.part)
        elif args.cmd == "midi":
            from .midi import to_midi

            inputs = []
            for item in args.input:
                part, _, path = item.partition("=")
                if not path:
                    raise ValueError(f"--input needs part=path, got '{item}'")
                inputs.append((part, path))
            to_midi(inputs, args.out, args.bpm, args.models)
        elif args.cmd == "encode":
            from .encode import to_mp3

            to_mp3(args.input, args.out, args.bitrate, args.title)
        elif args.cmd == "fetch":
            from .fetch import fetch

            fetch(args.url, args.out)
        elif args.cmd == "doctor":
            import torch

            events.emit(
                "done",
                python=sys.version.split()[0],
                torch=torch.__version__,
                mps=bool(torch.backends.mps.is_available()),
                models_dir=DEFAULT_MODELS,
            )
        return 0
    except KeyboardInterrupt:
        events.emit("error", message="cancelled")
        return 130
    except Exception as exc:
        if getattr(exc, "user_facing", False):  # already worded for the user
            events.emit("error", message=str(exc))
            return 1
        traceback.print_exc(file=sys.stderr)
        events.emit("error", message=f"{type(exc).__name__}: {exc}")
        return 1


if __name__ == "__main__":
    sys.exit(main())
