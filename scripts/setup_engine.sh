#!/bin/zsh
# Sets up the on-device engine (separation, beat/chord analysis, lyrics) in
# ~/Library/Application Support/Unweave/Engine (code in stemengine/, Python in .venv/).
# It lives there, not in this project folder, so the app never needs access to Documents.
#   scripts/setup_engine.sh          create or update the environment
#   scripts/setup_engine.sh --check  only report whether it works
# The app runs its own bundled copy of this script on first launch, passing:
#   UNWEAVE_UV          the uv to use (else uv from PATH)
#   UNWEAVE_ENGINE_SRC  the folder with stemengine/ and the requirements (else ../engine)
#   UNWEAVE_WHEELS      ready-built wheels (diffq), so nothing needs Apple's compiler
# Models are not downloaded here: each one is fetched the first time a song needs it and kept in
# ~/Library/Application Support/Unweave/Models.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
ENGINE="${UNWEAVE_ENGINE_SRC:-$ROOT/engine}"
UV="${UNWEAVE_UV:-$(command -v uv || true)}"
WHEELS="${UNWEAVE_WHEELS:-}"
HOME_DIR="${UNWEAVE_ENGINE_HOME:-$HOME/Library/Application Support/Unweave/Engine}"
VENV="$HOME_DIR/.venv"
PY="$VENV/bin/python"

check() {
  [[ -x "$PY" ]] || { echo "✗ no environment at $VENV"; return 1; }
  (cd "$HOME_DIR" && "$PY" -m stemengine doctor 2>/dev/null | tail -1) || { echo "✗ engine does not start"; return 1; }
}

if [[ "${1:-}" == "--check" ]]; then
  check
  exit $?
fi

if [[ "$(uname -m)" != "arm64" ]]; then
  echo "Unweave's engine needs an Apple Silicon Mac (M1 or later)." >&2
  exit 1
fi

if [[ -z "$UV" || ! -x "$UV" ]]; then
  echo "This script uses uv to install Python and the engine's packages." >&2
  echo "uv not found: install it from https://docs.astral.sh/uv/ and run this again." >&2
  exit 1
fi

# Some packages compile C code. The Command Line Tools' default SDK can be newer than their
# compiler, which breaks those builds; use the newest SDK the compiler accepts.
# Not when the app runs this with ready-built wheels: on a Mac without the Command Line Tools,
# even asking xcrun pops Apple's "install developer tools" dialog.
if [[ -z "$WHEELS" && -z "${SDKROOT:-}" ]]; then
  for sdk in /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk $(xcrun --show-sdk-path 2>/dev/null); do
    [[ -d "$sdk" ]] && { export SDKROOT="$sdk"; break; }
  done
fi

echo "› Python 3.12 environment in $VENV"
mkdir -p "$HOME_DIR"
# --managed-python: never probe the system's python3, which on a Mac without the Command Line Tools
# pops the same dialog; uv downloads its own Python 3.12 instead.
# --clear: only reached when the old environment's Python is gone (moved to another Mac, or uv's
# Python removed), and uv won't make a new environment over the broken one.
[[ -x "$PY" ]] || "$UV" venv --clear --managed-python --python 3.12 "$VENV"

echo "› installing packages (first time takes a few minutes, about 2 GB)"
LOCAL=()
# --only-binary: diffq must come from the shipped wheel; building it would need Apple's compiler.
[[ -n "$WHEELS" ]] && LOCAL=(--find-links "$WHEELS" --only-binary diffq)
"$UV" pip install --python "$PY" "${LOCAL[@]}" -r "$ENGINE/requirements.txt"
"$UV" pip install --python "$PY" --no-deps -r "$ENGINE/requirements-nodeps.txt"

echo "› engine code"
rsync -a --delete --exclude __pycache__ "$ENGINE/stemengine/" "$HOME_DIR/stemengine/"
# The app's copy can be read-only (an app run from a locked folder); keep ours writable for the next update.
chmod -R u+w "$HOME_DIR/stemengine"

echo "› checking"
check && echo "✓ engine ready. Open Unweave and drop a song in."
