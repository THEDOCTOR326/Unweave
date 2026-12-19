#!/bin/zsh
# Runs the checks that need no window, songs or AI models:
#   engine/tests/test_resplit.py  splitting a song again gives exactly the new parts
#   engine/tests/test_fetch.py    YouTube audio: decoding, one video only, live streams, error wording
#   app/Tests/Checks.swift        old song files load, speed steps, safe file names
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

PY="$ROOT/engine/.venv/bin/python"
[[ -x "$PY" ]] || PY="$HOME/Library/Application Support/Unweave/Engine/.venv/bin/python"
"$PY" "$ROOT/engine/tests/test_resplit.py"
"$PY" "$ROOT/engine/tests/test_fetch.py"

if [[ -z "${SDKROOT:-}" ]]; then
  for sdk in /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk $(xcrun --show-sdk-path 2>/dev/null); do
    [[ -d "$sdk" ]] && { export SDKROOT="$sdk"; break; }
  done
fi
srcs=("$ROOT"/app/Sources/*.swift)
srcs=(${srcs:#*/UnweaveApp.swift})   # the app's @main; the checks bring their own
OUT="$(mktemp -d)"
swiftc -suppress-warnings -parse-as-library -swift-version 5 -target arm64-apple-macos14.0 -sdk "$SDKROOT" \
  "${srcs[@]}" "$ROOT/app/Tests/Checks.swift" -o "$OUT/checks"
"$OUT/checks" "$ROOT/app/Tests/song-v0.1.json"
rm -rf "$OUT"
