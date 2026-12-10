#!/bin/bash
# Downloads svale-600M (3dio-ai, a Danish fine-tune of NVIDIA parakeet-tdt-0.6b-v3) and converts it
# to MLX for the "Hurtig" engine. Needs ~4 GB free while converting; leaves ~1.2 GB.
# The model is under the NVIDIA Open Model License with CoRal use restrictions — see its model card:
# https://huggingface.co/3dio-ai/svale-600M
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=models/svale-mlx
if [ -f "$OUT/model.safetensors" ]; then echo "svale already installed"; exit 0; fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
uv venv -q --python 3.12 "$TMP/venv"
uv pip install -q --python "$TMP/venv/bin/python" torch pyyaml numpy huggingface_hub
NEMO=$("$TMP/venv/bin/python" -c "from huggingface_hub import hf_hub_download; print(hf_hub_download('3dio-ai/svale-600M', 'svale-600M.nemo', local_dir='$TMP'))")
"$TMP/venv/bin/python" tools/convert_parakeet_nemo.py "$NEMO" "$OUT" --delete-src
echo "svale installed in engine/$OUT"
