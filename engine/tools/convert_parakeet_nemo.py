"""Convert a NeMo Parakeet (.nemo) checkpoint to parakeet-mlx's format.

Usage: python convert_parakeet_nemo.py <model.nemo> <out_dir> [--delete-src]
--delete-src removes the .nemo once its weights are in memory (for low-disk machines).
Needs torch, pyyaml, numpy.
"""
import json
import re
import struct
import sys
import tarfile
from pathlib import Path

import numpy as np
import torch
import yaml


def save_safetensors(tensors: dict, path: str):
    """Minimal safetensors writer (avoids a safetensors dependency)."""
    header, offset = {}, 0
    for k, a in tensors.items():
        header[k] = {"dtype": "F16", "shape": list(a.shape), "data_offsets": [offset, offset + a.nbytes]}
        offset += a.nbytes
    h = json.dumps(header, separators=(",", ":")).encode()
    h += b" " * ((8 - len(h) % 8) % 8)
    with open(path, "wb") as f:
        f.write(struct.pack("<Q", len(h)))
        f.write(h)
        for a in tensors.values():
            f.write(np.ascontiguousarray(a).tobytes())


src, dst = Path(sys.argv[1]), Path(sys.argv[2])
delete_src = "--delete-src" in sys.argv
dst.mkdir(parents=True, exist_ok=True)

tar = tarfile.open(src)
names = {Path(n).name: n for n in tar.getnames()}
cfg = yaml.safe_load(tar.extractfile(names["model_config.yaml"]))
sd = torch.load(tar.extractfile(names["model_weights.ckpt"]), map_location="cpu", weights_only=False)

out = {}
lstm = {}
for k, v in sd.items():
    if k.startswith("preprocessor.") or k.endswith("num_batches_tracked"):
        continue
    m = re.match(r"(decoder\.prediction\.dec_rnn\.lstm)\.(weight_ih|weight_hh|bias_ih|bias_hh)_l(\d+)", k)
    if m:
        lstm.setdefault(m.group(3), {})[m.group(2)] = v
        continue
    if v.ndim == 4:  # Conv2d [out,in,kh,kw] -> [out,kh,kw,in]
        v = v.permute(0, 2, 3, 1)
    elif v.ndim == 3:  # Conv1d [out,in,k] -> [out,k,in]
        v = v.permute(0, 2, 1)
    out[k] = v.contiguous().numpy().astype(np.float16)

for layer, p in lstm.items():
    base = f"decoder.prediction.dec_rnn.lstm.{layer}"
    out[f"{base}.Wx"] = p["weight_ih"].numpy().astype(np.float16)
    out[f"{base}.Wh"] = p["weight_hh"].numpy().astype(np.float16)
    out[f"{base}.bias"] = (p["bias_ih"] + p["bias_hh"]).numpy().astype(np.float16)

del sd, lstm
tar.close()
(dst / "config.json").write_text(json.dumps(cfg, indent=1))
if delete_src:
    src.unlink()
save_safetensors(out, str(dst / "model.safetensors"))
print(f"wrote {len(out)} tensors to {dst}")
