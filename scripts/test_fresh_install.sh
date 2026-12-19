#!/bin/zsh
# Rehearses a first launch on a Mac that has never had Unweave, uv, Python or Apple's developer tools.
# It unzips the release into a throwaway home folder ("fresh home", with a space, like real paths),
# marks it as downloaded from the web, makes it read-only (like running it from Downloads), and puts
# stand-ins for xcrun, cc, git and python3 first in PATH: any use of them is logged and fails.
# Then it sets up the engine through the app's own setup code, twice: once quit mid-install like a
# person closing the app, once to the end. Last it checks the engine works: health check,
# separating the synthetic test song, and a YouTube download through the engine's own Deno.
#
#   scripts/release.sh && scripts/test_fresh_install.sh [work folder]
#
# Downloads about 2 GB (Python, packages, one separation model) into the work folder.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"
ZIP="$ROOT/build/Unweave-$VERSION.zip"
[[ -f "$ZIP" ]] || { echo "no $ZIP: run scripts/release.sh first" >&2; exit 1; }
WORK="${1:-$(mktemp -d)}"
FRESH="$WORK/fresh home"
APP="$FRESH/Downloads/Unweave.app"
ENGINE="$FRESH/Library/Application Support/Unweave/Engine"
STUBS="$WORK/stubs"
LOG="$WORK/stubs.log"
[[ ! -e "$FRESH" ]] || { echo "$FRESH already exists" >&2; exit 1; }
mkdir -p "$FRESH/Downloads" "$STUBS"

echo "› unzipping like a download"
ditto -x -k "$ZIP" "$FRESH/Downloads"
find "$APP" -type f -exec xattr -w com.apple.quarantine "0083;$(printf %x "$(date +%s)");Safari;" {} +
chmod -R a-w "$APP"
for tool in xcrun cc clang gcc git python3 make; do
  printf '#!/bin/sh\necho "%s $*" >> "%s"\nexit 1\n' "$tool" "$LOG" > "$STUBS/$tool"
  chmod +x "$STUBS/$tool"
done

echo "› building the runner"
cat > "$WORK/Runner.swift" <<'EOF'
import Foundation

// Runs the app's own first-launch setup against the app at argv[1] and prints how it ends.
// With --quit-during-install it quits the way the app does (the will-terminate notification)
// 3 seconds into the package install, while uv is still downloading.
@main
struct Runner {
    static func main() {
        let app = URL(fileURLWithPath: CommandLine.arguments[1])
        let quit = CommandLine.arguments.contains("--quit-during-install")
        let setup = EngineSetupModel()
        setup.start(engine: app.appendingPathComponent("Contents/Resources/engine"),
                    uv: app.appendingPathComponent("Contents/Helpers/uv"))
        var shown = ""
        var quitAt: Date?
        while true {
            RunLoop.main.run(until: Date().addingTimeInterval(1))
            switch setup.phase {
            case .running(let step, _):
                if step != shown { print("  step: \(step)"); fflush(stdout); shown = step }
                if quit, quitAt == nil, step.contains("install") { quitAt = Date().addingTimeInterval(3) }
                if let q = quitAt, Date() > q {
                    NotificationCenter.default.post(name: NSNotification.Name("NSApplicationWillTerminateNotification"), object: nil)
                    RunLoop.main.run(until: Date().addingTimeInterval(2))
                    print("end: quit"); exit(3)
                }
            case .done: print("end: done"); exit(0)
            case .failed(let why): print("end: failed: \(why)"); exit(1)
            case .idle: print("end: idle (the app carries no engine?)"); exit(2)
            }
        }
    }
}
EOF
SDK="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
[[ -d "$SDK" ]] || SDK="$(xcrun --show-sdk-path)"
srcs=("$ROOT"/app/Sources/*.swift)
srcs=(${srcs:#*/UnweaveApp.swift})
swiftc -suppress-warnings -parse-as-library -swift-version 5 -target arm64-apple-macos14.0 -sdk "$SDK" \
  "${srcs[@]}" "$WORK/Runner.swift" -o "$WORK/runner"

# A clean environment: nothing from this Mac's shell (no uv cache, no SDKROOT, no PATH tools).
fresh() { env -i HOME="$FRESH" CFFIXED_USER_HOME="$FRESH" USER="$USER" TMPDIR="${TMPDIR:-/tmp}" LANG=en_US.UTF-8 \
  PATH="$STUBS:/usr/bin:/bin:/usr/sbin:/sbin" "$@"; }

echo "› setup, quit during the install"
fresh "$WORK/runner" "$APP" --quit-during-install | tee "$WORK/run1.txt" || true
grep -q "^end: quit" "$WORK/run1.txt" || { echo "✗ expected the run to be quit mid-install" >&2; exit 1; }
[[ ! -f "$ENGINE/installed.txt" ]] || { echo "✗ a quit setup must not be marked installed" >&2; exit 1; }
echo "  installer still running after the quit: $(pgrep -f "$ENGINE" >/dev/null && echo yes || echo no)"

echo "› setup again, to the end"
fresh "$WORK/runner" "$APP" | tee "$WORK/run2.txt" || true
grep -q "^end: done" "$WORK/run2.txt" || { echo "✗ setup didn't finish" >&2; exit 1; }
[[ -f "$ENGINE/installed.txt" ]] || { echo "✗ no installed.txt after setup" >&2; exit 1; }
# Copied out of a read-only app, the engine code must still be writable, or the next update can't replace it.
[[ -w "$ENGINE/stemengine" && -w "$ENGINE/stemengine/cli.py" ]] || { echo "✗ the engine code was copied read-only" >&2; exit 1; }

echo "› engine health check"
cd "$ENGINE"
fresh .venv/bin/python -m stemengine doctor | tee "$WORK/doctor.txt"
grep -q '"mps": true' "$WORK/doctor.txt" || { echo "✗ the engine can't use the Mac's GPU" >&2; exit 1; }

echo "› separating the synthetic test song"
fresh .venv/bin/python "$ROOT/engine/tests/make_test_song.py" "$WORK/song" > /dev/null
fresh .venv/bin/python -m stemengine separate --input "$WORK/song/test_song.wav" --out "$WORK/parts" | tail -1
for part in vocals drums bass other; do
  [[ -s "$WORK/parts/$part.wav" ]] || { echo "✗ no $part part" >&2; exit 1; }
done
echo "  parts: $(cd "$WORK/parts" && ls *.wav | tr '\n' ' ')"

echo "› YouTube download through the engine's own Deno (a Creative Commons video)"
fresh .venv/bin/python -c 'from stemengine import fetch; print("  runtime:", fetch.js_runtime())' | tee "$WORK/runtime.txt"
grep -q "$ENGINE/.venv/bin/deno" "$WORK/runtime.txt" || { echo "✗ not using the engine's Deno" >&2; exit 1; }
fresh .venv/bin/python -m stemengine fetch --url "https://www.youtube.com/watch?v=aqz-KE-bpKQ" --out "$WORK/fetch" | tail -1 | cut -c1-160
[[ -s "$WORK/fetch/source.wav" ]] || { echo "✗ the download made no audio" >&2; exit 1; }

if [[ -s "$LOG" ]]; then echo "✗ developer tools were asked for:" >&2; cat "$LOG" >&2; exit 1; fi
echo "✓ fresh install works: no developer tools, read-only app, quit-and-reopen safe"

cd "$ROOT"
chmod -R u+w "$FRESH"
for d in "fresh home" stubs song parts fetch; do rm -rf "${WORK:?}/${d:?}"; done
