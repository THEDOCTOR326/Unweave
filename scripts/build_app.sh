#!/bin/zsh
# Builds build/Unweave.app with swiftc (no Xcode or SwiftPM needed).
#   scripts/build_app.sh            release build
#   scripts/build_app.sh debug      debug build
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CONFIG="${1:-release}"
APP="$ROOT/build/Unweave.app"
VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"

# The Command Line Tools' default SDK can be newer than its compiler; pick the newest SDK this swiftc accepts.
if [[ -z "${SDKROOT:-}" ]]; then
  for sdk in /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk $(xcrun --show-sdk-path 2>/dev/null); do
    [[ -d "$sdk" ]] && { export SDKROOT="$sdk"; break; }
  done
fi

OPT=(-O)
[[ "$CONFIG" == "debug" ]] && OPT=(-Onone -g)

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "› compiling ($CONFIG) with $(basename "$SDKROOT")"
swiftc "${OPT[@]}" -parse-as-library -swift-version 5 \
  -target arm64-apple-macos14.0 -sdk "$SDKROOT" \
  -module-name Unweave \
  "$ROOT"/app/Sources/*.swift \
  -o "$APP/Contents/MacOS/Unweave"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Unweave</string>
  <key>CFBundleDisplayName</key><string>Unweave</string>
  <key>CFBundleIdentifier</key><string>app.unweave.mac</string>
  <key>CFBundleExecutable</key><string>Unweave</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.music</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
  <key>CFBundleDocumentTypes</key><array><dict>
    <key>CFBundleTypeName</key><string>Audio</string>
    <key>CFBundleTypeRole</key><string>Viewer</string>
    <key>LSHandlerRank</key><string>Alternate</string>
    <key>LSItemContentTypes</key><array><string>public.audio</string><string>public.movie</string></array>
  </dict></array>
</dict></plist>
PLIST

# The engine's code runs from Application Support (not from this project folder, which may sit in
# Documents: macOS would ask every new build for access to it). Keep that copy in step.
ENGINE_HOME="$HOME/Library/Application Support/Unweave/Engine"
mkdir -p "$ENGINE_HOME"
rsync -a --delete --exclude __pycache__ "$ROOT/engine/stemengine/" "$ENGINE_HOME/stemengine/"
[[ -x "$ENGINE_HOME/.venv/bin/python" ]] || echo "! engine environment missing: run scripts/setup_engine.sh"

[[ -f "$ROOT/app/Resources/AppIcon.icns" ]] && cp "$ROOT/app/Resources/AppIcon.icns" "$APP/Contents/Resources/"

# The engine travels inside the app, so a downloaded copy can set itself up on first launch.
BUNDLED="$APP/Contents/Resources/engine"
mkdir -p "$BUNDLED"
rsync -a --exclude __pycache__ "$ROOT/engine/stemengine" "$BUNDLED/"
cp "$ROOT/engine/requirements.txt" "$ROOT/engine/requirements-nodeps.txt" "$ROOT/scripts/setup_engine.sh" "$BUNDLED/"
[[ -f "$ROOT/THIRD_PARTY_NOTICES.md" ]] && cp "$ROOT/THIRD_PARTY_NOTICES.md" "$APP/Contents/Resources/"
# Finder metadata copied in with the files makes codesign refuse the bundle.
xattr -cr "$APP"
# uv and ready-built wheels: put in build/vendor by scripts/release.sh.
if [[ -x "$ROOT/build/vendor/uv" ]]; then
  mkdir -p "$APP/Contents/Helpers"
  cp "$ROOT/build/vendor/uv" "$APP/Contents/Helpers/uv"
  codesign --force --sign - "$APP/Contents/Helpers/uv"
fi
if ls "$ROOT"/build/vendor/wheels/*.whl >/dev/null 2>&1; then
  mkdir -p "$BUNDLED/wheels"
  cp "$ROOT"/build/vendor/wheels/*.whl "$BUNDLED/wheels/"
fi
codesign --force --sign - "$APP" >/dev/null 2>&1 || true
echo "✓ built $APP"
