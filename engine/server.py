"""Pladder speech engine: a local HTTP server that keeps the models warm.

POST /transcribe?engine=precise|fast   body: 16 kHz mono int16 little-endian PCM
  -> {"text", "raw", "language", "ms"}
GET  /health -> {"ok": true, "engines": [...]}

precise = Whisper large-v3-turbo (MLX) with the personal word list as prompt
fast    = svale-600M (Danish Parakeet, MLX), greedy, rule-based clean-up
Binds to 127.0.0.1 only. Single-threaded: MLX state is bound to the thread that loaded it.
"""
import json
import os
import re
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlparse

import numpy as np

HERE = Path(__file__).parent
PORT = int(os.environ.get("PLADDER_PORT", "47811"))
SUPPORT = Path.home() / "Library/Application Support/Pladder"
DICT_PATH = SUPPORT / "dictionary.json"
WHISPER_REPO = "mlx-community/whisper-large-v3-turbo"
SVALE_PATH = HERE / "models/svale-mlx"
SR = 16000
PAD = np.zeros(SR // 2, np.float32)  # trailing silence: stops the last word being clipped
FILLERS = re.compile(r"(?<![\wæøå])(øh+m*|øhm|hmm+|ehm*|uh+m*|um+)(?![\wæøå])[,.]?", re.IGNORECASE)

# A starting word list for people who mix Danish and English tech/work talk. Edit it in the app.
DEFAULT_DICT = {
    "words": ["deploy", "merge", "pull request", "PR", "feature", "roadmap", "draft", "meeting",
              "update", "tracking", "checkout", "webshop", "Slack", "GitHub", "Shopify"],
    "replacements": [],
}

lock = threading.Lock()
_models = {}
_dict_cache = {"mtime": None, "data": DEFAULT_DICT}


def log(*a):
    print(time.strftime("%H:%M:%S"), *a, file=sys.stderr, flush=True)


def load_dictionary():
    try:
        m = DICT_PATH.stat().st_mtime
    except FileNotFoundError:
        SUPPORT.mkdir(parents=True, exist_ok=True)
        DICT_PATH.write_text(json.dumps(DEFAULT_DICT, indent=2, ensure_ascii=False))
        m = DICT_PATH.stat().st_mtime
    if m != _dict_cache["mtime"]:
        try:
            _dict_cache["data"] = json.loads(DICT_PATH.read_text())
            _dict_cache["mtime"] = m
        except (json.JSONDecodeError, OSError) as e:
            log("dictionary unreadable, keeping previous:", e)
    return _dict_cache["data"]


def whisper():
    if "whisper" not in _models:
        import mlx_whisper
        from mlx_whisper.transcribe import ModelHolder
        import mlx.core as mx
        ModelHolder.get_model(WHISPER_REPO, mx.float16)
        _models["whisper"] = mlx_whisper
    return _models["whisper"]


def svale():
    if "svale" not in _models:
        from parakeet_mlx import from_pretrained
        _models["svale"] = from_pretrained(str(SVALE_PATH))
    return _models["svale"]


def _sub_phrase(text, phrase, repl):
    pat = r"(?<![\wæøå])" + re.escape(phrase) + r"(?![\wæøå])"
    return re.sub(pat, lambda _: repl, text, flags=re.IGNORECASE)


def clean(text, d, sentence_case):
    t = FILLERS.sub(" ", text)
    t = re.sub(r"\s+", " ", t).strip()
    t = re.sub(r"\s+([,.!?])", r"\1", t)
    for r in sorted(d.get("replacements", []), key=lambda r: -len(r.get("from", ""))):
        if r.get("from"):
            t = _sub_phrase(t, r["from"], r.get("to", ""))
    for w in d.get("words", []):
        t = _sub_phrase(t, w, w)
    if t and sentence_case:
        t = t[0].upper() + t[1:]
        if t[-1] not in ".!?":
            t += "."
    return t


def speech_seconds(pcm):
    """Seconds of audio loud enough to be speech (30 ms frames above ~-36 dBFS)."""
    n = SR * 30 // 1000
    frames = pcm[: len(pcm) // n * n].reshape(-1, n)
    if not len(frames):
        return 0.0
    rms = np.sqrt((frames ** 2).mean(axis=1))
    return float((rms > 0.016).sum()) * 0.03


def _norm(w):
    return re.sub(r"[^\w]", "", w.lower())


def collapse_repeats(text):
    """Undo Whisper's repetition loops: 'den virker godt som den virker godt som den vi' -> 'den virker godt som'.
    A phrase of 3+ words repeated back to back, or of 1-2 words repeated 3+ times, is kept once;
    a cut-off start of the same phrase trailing after it is dropped too."""
    words = text.split()
    changed = True
    while changed:
        changed = False
        n = len(words)
        norm = [_norm(w) for w in words]
        for k in range(min(30, n // 2), 0, -1):
            for i in range(0, n - 2 * k + 1):
                phrase = norm[i:i + k]
                if norm[i + k:i + 2 * k] != phrase:
                    continue
                if k < 3 and norm[i + 2 * k:i + 3 * k] != phrase:
                    continue  # "bla bla", "very very": fine
                j = i + k
                while norm[j:j + k] == phrase:
                    j += k
                # trailing fragment of the same phrase (the loop got cut off mid-way)
                m = 0
                while j + m < n and m < k and (norm[j + m] == phrase[m] or
                                               (j + m == n - 1 and norm[j + m] and phrase[m].startswith(norm[j + m]))):
                    m += 1
                if j + m == n:
                    j = n
                words = words[:i + k] + words[j:]
                changed = True
                break
            if changed:
                break
    return " ".join(words)


def looks_like_prompt_echo(text, prompt):
    """Whisper sometimes repeats its prompt on near-silent audio."""
    return "ordliste" in text.lower() or (len(text) > 20 and text.strip(" .") in prompt)


def transcribe(pcm: np.ndarray, engine: str):
    d = load_dictionary()
    audio = np.concatenate([pcm, PAD])
    if engine == "fast":
        if not (SVALE_PATH / "model.safetensors").exists():
            raise FileNotFoundError("Hurtig er ikke installeret: kør ./install.sh --fast")
        import mlx.core as mx
        from parakeet_mlx.audio import get_logmel
        m = svale()
        raw = m.generate(get_logmel(mx.array(audio), m.preprocessor_config))[0].text.strip()
        return clean(raw, d, sentence_case=True), raw, "da"

    words = d.get("words", [])
    prompt = ("Ordliste: " + ", ".join(words) + ".") if words else None
    mw = whisper()
    # Nobody says more than ~6 tokens a second; cap the output so a repetition loop can't run on
    # (it also stops a loop from costing seconds of decoding).
    budget = max(24, int(len(pcm) / SR * 10) + 12)
    kw = dict(path_or_hf_repo=WHISPER_REPO, initial_prompt=prompt, condition_on_previous_text=False,
              temperature=(0.0, 0.2, 0.4), sample_len=budget)
    r = mw.transcribe(audio, **kw)
    if r.get("language") not in ("da", "en"):  # mixed Danish/English: never Norwegian/Swedish/...
        r = mw.transcribe(audio, language="da", **kw)
    raw = collapse_repeats(r["text"].strip())
    if prompt and looks_like_prompt_echo(raw, prompt):
        raw = ""
    return clean(raw, d, sentence_case=False), raw, r.get("language")


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def _json(self, code, obj):
        body = json.dumps(obj, ensure_ascii=False).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if urlparse(self.path).path == "/health":
            self._json(200, {"ok": True, "engines": sorted(_models)})
        else:
            self._json(404, {"error": "not found"})

    def do_POST(self):
        u = urlparse(self.path)
        if u.path != "/transcribe":
            return self._json(404, {"error": "not found"})
        engine = parse_qs(u.query).get("engine", ["precise"])[0]
        n = int(self.headers.get("Content-Length", "0"))
        pcm = np.frombuffer(self.rfile.read(n), np.int16).astype(np.float32) / 32768
        # Too short, or no real speech in it: nothing was said (Whisper would invent something).
        if len(pcm) < SR * 0.6 or speech_seconds(pcm) < 0.3:
            return self._json(200, {"text": "", "raw": "", "language": None, "ms": 0})
        t = time.perf_counter()
        try:
            with lock:
                text, raw, lang = transcribe(pcm, engine)
        except Exception as e:  # report, never crash the server
            log("transcribe failed:", repr(e))
            return self._json(500, {"error": str(e)})
        ms = round((time.perf_counter() - t) * 1000)
        log(f"{engine} {len(pcm)/SR:.1f}s audio -> {ms} ms [{lang}] {text[:80]!r}")
        self._json(200, {"text": text, "raw": raw, "language": lang, "ms": ms})


def warm(engine):
    with lock:
        transcribe(np.random.default_rng(0).normal(0, 0.05, SR).astype(np.float32), engine)


if __name__ == "__main__":
    load_dictionary()
    t = time.perf_counter()
    warm("precise")
    log(f"whisper warm in {time.perf_counter() - t:.1f}s")
    if os.environ.get("PLADDER_WARM_FAST") == "1":
        warm("fast")
    # Single-threaded on purpose: MLX streams belong to the thread that created them.
    srv = HTTPServer(("127.0.0.1", PORT), Handler)
    log(f"listening on 127.0.0.1:{PORT}")
    srv.serve_forever()
