"""Convert a Hugging Face Whisper checkpoint (safetensors) to mlx-whisper's format.

Usage: python convert_whisper_hf.py <hf_dir> <out_dir>
"""
import json
import re
import sys
from pathlib import Path

import mlx.core as mx

src, dst = Path(sys.argv[1]), Path(sys.argv[2])
dst.mkdir(parents=True, exist_ok=True)
cfg = json.loads((src / "config.json").read_text())

dims = {
    "n_mels": cfg["num_mel_bins"],
    "n_audio_ctx": cfg["max_source_positions"],
    "n_audio_state": cfg["d_model"],
    "n_audio_head": cfg["encoder_attention_heads"],
    "n_audio_layer": cfg["encoder_layers"],
    "n_vocab": cfg["vocab_size"],
    "n_text_ctx": cfg["max_target_positions"],
    "n_text_state": cfg["d_model"],
    "n_text_head": cfg["decoder_attention_heads"],
    "n_text_layer": cfg["decoder_layers"],
    "model_type": "whisper",
}

LAYER_RENAMES = [
    ("self_attn.q_proj", "attn.query"),
    ("self_attn.k_proj", "attn.key"),
    ("self_attn.v_proj", "attn.value"),
    ("self_attn.out_proj", "attn.out"),
    ("self_attn_layer_norm", "attn_ln"),
    ("encoder_attn.q_proj", "cross_attn.query"),
    ("encoder_attn.k_proj", "cross_attn.key"),
    ("encoder_attn.v_proj", "cross_attn.value"),
    ("encoder_attn.out_proj", "cross_attn.out"),
    ("encoder_attn_layer_norm", "cross_attn_ln"),
    ("final_layer_norm", "mlp_ln"),
    ("fc1", "mlp1"),
    ("fc2", "mlp2"),
]


def rename(k: str):
    k = k.removeprefix("model.")
    if k in ("encoder.embed_positions.weight", "proj_out.weight"):
        return None  # sinusoidal (recomputed) / tied to token embedding
    if k == "decoder.embed_positions.weight":
        return "decoder.positional_embedding"
    if k.startswith("decoder.embed_tokens."):
        return k.replace("decoder.embed_tokens", "decoder.token_embedding")
    if k.startswith("encoder.layer_norm."):
        return k.replace("encoder.layer_norm", "encoder.ln_post")
    if k.startswith("decoder.layer_norm."):
        return k.replace("decoder.layer_norm", "decoder.ln")
    m = re.match(r"(encoder|decoder)\.layers\.(\d+)\.(.+)", k)
    if m:
        side, i, rest = m.groups()
        for a, b in LAYER_RENAMES:
            if rest.startswith(a + "."):
                return f"{side}.blocks.{i}.{b}{rest[len(a):]}"
        raise KeyError(k)
    if re.match(r"encoder\.conv[12]\.", k):
        return k
    raise KeyError(k)


weights = mx.load(str(src / "model.safetensors"))
out = {}
for k, v in weights.items():
    nk = rename(k)
    if nk is None:
        continue
    if re.match(r"encoder\.conv[12]\.weight", nk):
        v = v.transpose(0, 2, 1)  # torch [out,in,k] -> mlx [out,k,in]
    out[nk] = v.astype(mx.float16)

mx.save_safetensors(str(dst / "weights.safetensors"), out)
(dst / "config.json").write_text(json.dumps(dims, indent=2))
print(f"wrote {len(out)} tensors to {dst}")
