#!/bin/bash
# Build ~/pladder/Pladder.app from Sources/ (Command Line Tools only, no Xcode project).
set -euo pipefail
cd "$(dirname "$0")"
APP="../Pladder.app"
BIN="$APP/Contents/MacOS"
mkdir -p "$BIN" "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/Info.plist"
[ -f AppIcon.icns ] && cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp MenuBarIcon.png MenuBarIcon@2x.png "$APP/Contents/Resources/"
python3 Localization/check.py >/dev/null || { python3 Localization/check.py || true; echo "error: missing translations"; exit 1; }
mkdir -p "$APP/Contents/Resources/Localization" && cp Localization/*.json "$APP/Contents/Resources/Localization/"
xcrun swiftc -O -swift-version 5 -target arm64-apple-macos26.0 Sources/*.swift -o "$BIN/Pladder"
# A stable local signing identity keeps macOS permissions (microphone, accessibility) across rebuilds;
# ad-hoc signing changes identity on every build and macOS would ask again.
# Set PLADDER_SIGN to your own self-signed code-signing identity (Keychain Access → Certificate Assistant).
IDENTITY="${PLADDER_SIGN:-}"
if [ -z "$IDENTITY" ]; then
  for candidate in "Pladder Local Signing" "Claude Voice Local Signing"; do
    if security find-identity -p codesigning 2>/dev/null | grep -q "$candidate"; then IDENTITY="$candidate"; break; fi
  done
fi
if [ -n "$IDENTITY" ] && security find-identity -p codesigning 2>/dev/null | grep -q "$IDENTITY"; then
  codesign --force --sign "$IDENTITY" --identifier local.pladder.app "$APP"
else
  echo "note: no local signing identity, signing ad-hoc (macOS asks for permissions again after each rebuild)"
  codesign --force --sign - --identifier local.pladder.app "$APP"
fi
echo "built $APP"
