#!/bin/zsh
# Builds the download people get from GitHub: build/Unweave-for-Mac.zip. The name has no version on
# purpose: GitHub names a release's own "Source code (zip)" Unweave-<version>.zip, which has no app in it,
# and a fixed name keeps .../releases/latest/download/Unweave-for-Mac.zip working for every release.
# The app inside carries uv, its engine code and a ready-built diffq wheel, and sets itself up on
# first launch (see app/Sources/EngineSetup.swift). AI models are never included.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VENDOR="$ROOT/build/vendor"
UV_VERSION="0.13.10"
mkdir -p "$VENDOR/wheels"

UV="$(command -v uv || true)"
[[ -n "$UV" ]] || { echo "uv not found" >&2; exit 1; }
[[ "$("$UV" --version)" == "uv $UV_VERSION "* ]] || { echo "release expects uv $UV_VERSION, found: $("$UV" --version)" >&2; exit 1; }
cp "$UV" "$VENDOR/uv"

# The Command Line Tools' default SDK can be newer than their compiler; use the newest one it accepts.
if [[ -z "${SDKROOT:-}" ]]; then
  for sdk in /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk $(xcrun --show-sdk-path 2>/dev/null); do
    [[ -d "$sdk" ]] && { export SDKROOT="$sdk"; break; }
  done
fi

# diffq has C code and no ready-made wheel for Python 3.12; build it once here, for macOS 14 or
# older, so it installs on every macOS Unweave supports and not just this Mac's.
wheels=("$VENDOR"/wheels/diffq-0.2.4-cp312-cp312-macosx_*_arm64.whl(N))
if (( ${#wheels} == 0 )); then
  MACOSX_DEPLOYMENT_TARGET=14.0 "$UV" tool run --python 3.12 --from pip pip wheel --no-deps diffq==0.2.4 -w "$VENDOR/wheels"
  wheels=("$VENDOR"/wheels/diffq-0.2.4-cp312-cp312-macosx_*_arm64.whl(N))
fi
(( ${#wheels} == 1 )) || { echo "expected one diffq wheel; got: $(ls "$VENDOR/wheels")" >&2; exit 1; }
CHECK="$(mktemp -d)"
unzip -q -o "${wheels[1]}" 'diffq/*.so' -d "$CHECK"
MINOS="$(otool -l "$CHECK"/diffq/*.so | awk '/minos/ {print $2; exit}')"
rm -rf "${CHECK:?}"
[[ "${MINOS%%.*}" -le 14 ]] || { echo "diffq wheel needs macOS $MINOS; Unweave supports 14" >&2; exit 1; }

# Every package must have a ready-made download for the oldest macOS Unweave supports: otherwise uv would
# try to build it from source there, which needs Apple's developer tools. beat_this is skipped: it is
# pure Python, built from its pinned archive without a compiler.
CHECK="$(mktemp -d)"
grep -v '^beat_this' "$ROOT/engine/requirements.txt" > "$CHECK/requirements.txt"
MACOSX_DEPLOYMENT_TARGET=14.0 "$UV" pip compile "$CHECK/requirements.txt" -q -o /dev/null --python-version 3.12 \
  --python-platform aarch64-apple-darwin --only-binary :all: --find-links "$VENDOR/wheels" \
  || { echo "✗ a package has no ready-made download for macOS 14 (see above)" >&2; exit 1; }
MACOSX_DEPLOYMENT_TARGET=14.0 "$UV" pip compile "$ROOT/engine/requirements-nodeps.txt" -q -o /dev/null --no-deps \
  --python-version 3.12 --python-platform aarch64-apple-darwin --only-binary :all: \
  || { echo "✗ a package has no ready-made download for macOS 14 (see above)" >&2; exit 1; }
rm -rf "${CHECK:?}"

"$ROOT/scripts/build_app.sh"
codesign --verify --deep --strict "$ROOT/build/Unweave.app"

ZIP="$ROOT/build/Unweave-for-Mac.zip"
rm -f "$ZIP"
# No extended attributes: macOS tags files with local-only provenance, and other unzip tools would
# leave them in the app as "._" files that break its signature.
ditto -c -k --norsrc --noextattr --keepParent "$ROOT/build/Unweave.app" "$ZIP"
echo "✓ $ZIP ($(du -h "$ZIP" | cut -f1))"
