#!/bin/bash
# Rasterise an SVG with headless Chrome (handles the SVG crayon filters faithfully).
# usage: render.sh in.svg out.png [size]
set -euo pipefail
IN=$(cd "$(dirname "$1")" && pwd)/$(basename "$1"); OUT=$2; SIZE=${3:-1024}
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
printf '<html><body style="margin:0;background:transparent"><img src="file://%s" width="%s" height="%s"></body></html>' "$IN" "$SIZE" "$SIZE" > "$TMP/p.html"
"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" --headless=new --disable-gpu --hide-scrollbars \
  --user-data-dir="$TMP/prof" --default-background-color=00000000 --force-device-scale-factor=1 \
  --window-size="$SIZE,$SIZE" --screenshot="$OUT" "file://$TMP/p.html" >/dev/null 2>&1
