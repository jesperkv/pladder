#!/bin/bash
# Installs Pladder: the local speech engine (Python/MLX) + the macOS app.
#   ./install.sh          Præcis engine (Whisper large-v3-turbo, Danish + English)
#   ./install.sh --fast        also the Hurtig engine (svale-600M, Danish Parakeet; ~2.5 GB download + conversion)
#   ./install.sh --translate   also hold ⇧ to write in English (Whisper large-v3 4-bit, ~0.9 GB)
set -euo pipefail
cd "$(dirname "$0")"
ROOT="$(pwd)"

say()  { printf "\033[1m▸ %s\033[0m\n" "$*"; }
die()  { printf "\033[31m✗ %s\033[0m\n" "$*" >&2; exit 1; }

[ "$(uname -m)" = "arm64" ] || die "Pladder needs an Apple Silicon Mac (M1 or newer)."
MAJOR=$(sw_vers -productVersion | cut -d. -f1)
[ "$MAJOR" -ge 26 ] || die "Pladder needs macOS 26 (Tahoe) or newer for Liquid Glass. You have $(sw_vers -productVersion)."
xcrun --find swiftc >/dev/null 2>&1 || die "Swift is missing. Run: xcode-select --install"
command -v uv >/dev/null 2>&1 || die "uv is missing. Install it from https://docs.astral.sh/uv/ (e.g. 'brew install uv') and run this again."

say "Setting up the speech engine"
uv venv -q --python 3.12 engine/.venv
uv pip install -q --python engine/.venv/bin/python -r engine/requirements.txt

say "Downloading Whisper large-v3-turbo (~1.6 GB, once)"
engine/.venv/bin/python -c "from huggingface_hub import snapshot_download; snapshot_download('mlx-community/whisper-large-v3-turbo')"

for arg in "$@"; do
  case "$arg" in
    --fast)
      say "Setting up the Hurtig engine (svale-600M)"
      engine/tools/setup_fast.sh ;;
    --translate)
      say "Downloading Whisper large-v3 4-bit for speak-Danish-write-English (~0.9 GB, once)"
      engine/.venv/bin/python -c "from huggingface_hub import snapshot_download; snapshot_download('mlx-community/whisper-large-v3-4bit')" ;;
  esac
done

say "Building Pladder.app"
app/build.sh
defaults write local.pladder.app enginePath "$ROOT/engine"

say "Done. Start it with:  open \"$ROOT/Pladder.app\""
echo "  First run: allow the microphone, then turn Pladder on under"
echo "  System Settings → Privacy & Security → Accessibility."
echo "  Hold right ⌥ in any text field, talk, release."
