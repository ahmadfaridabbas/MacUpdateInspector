#!/bin/bash
# Builds "MacUpdate Inspector.app" into ./build. Run on a Mac with Xcode or the Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="MacUpdate Inspector"
EXE="MacUpdateInspector"
APP="build/$APP_NAME.app"

echo "→ Compiling (release, Apple Silicon + Intel)…"
if swift build -c release --arch arm64 --arch x86_64 >/dev/null 2>&1; then
  BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/$EXE"
else
  echo "  Universal build unavailable, building for this Mac only…"
  swift build -c release
  BIN="$(swift build -c release --show-bin-path)/$EXE"
fi

echo "→ Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$EXE"
cp Support/Info.plist "$APP/Contents/Info.plist"

# App icon drawn from an SF Symbol-free gradient using built-in tools.
if command -v sips >/dev/null && command -v iconutil >/dev/null; then
  ICONSET="build/AppIcon.iconset"; rm -rf "$ICONSET"; mkdir -p "$ICONSET"
  swift Support/make-icon.swift "build/icon-1024.png" >/dev/null 2>&1 || true
  if [ -f build/icon-1024.png ]; then
    for s in 16 32 128 256 512; do
      sips -z $s $s build/icon-1024.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
      sips -z $((s*2)) $((s*2)) build/icon-1024.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
    done
    iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
  fi
fi

echo "→ Signing for this Mac (ad-hoc)"
codesign --force --deep --sign - "$APP"

echo "✓ Done: $APP"
echo "  Drag it into /Applications, or run: open \"$APP\""
