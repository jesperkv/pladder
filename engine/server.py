"""Pladder speech engine: a local HTTP server that keeps the models warm.

POST /transcribe?engine=precise|fast&task=transcribe|translate&commands=0|1
     header X-Pladder-Context: base64 UTF-8 text just before the cursor (optional)
     body: 16 kHz mono int16 little-endian PCM
  -> {"text", "raw", "language", "ms", "command"}   command: null | "undo"
GET  /health -> {"ok": true, "engines": [...], "translate": bool}

precise   = Whisper large-v3 4-bit (MLX) when installed, else large-v3-turbo: one encoder pass, language picked between da/en,
            prompt = personal word list + the text before your cursor
fast      = svale-600M (Danish Parakeet, MLX), greedy, rule-based clean-up
translate = Whisper large-v3 4-bit (turbo was never trained to translate): speak Danish, get English
Binds to 127.0.0.1 only. Single-threaded: MLX state is bound to the thread that loaded it.
"""
import json
import os
import re
import unicodedata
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
TURBO_REPO = "mlx-community/whisper-large-v3-turbo"
TRANSLATE_REPO = "mlx-community/whisper-large-v3-4bit"
# Full large-v3 has 32 decoder layers to turbo's 4: fewer misheard Danish words (11.8% vs 13.9% WER on
# our clips) for ~0.5 s more per phrase. PLADDER_WHISPER=<repo> overrides.
SVALE_PATH = HERE / "models/svale-mlx"
SR = 16000
PAD = np.zeros(SR // 2, np.float32)  # trailing silence: stops the last word being clipped
FILLERS = re.compile(r"(?<![\wæøå])(øh+m*|øhm|hmm+|ehm*|uh+m*|um+)(?![\wæøå])[,.]?", re.IGNORECASE)

# A starting word list for people who mix Danish and English tech/work talk. Edit it in the app.
DEFAULT_DICT = {
    "words": ["Pladder", "deploy", "merge", "pull request", "PR", "feature", "roadmap", "draft", "meeting",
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


def _model_dir(repo):
    """Local snapshot of an MLX Whisper repo. Newer conversions name the weights model.safetensors,
    while mlx_whisper looks for weights.safetensors: bridge that with a symlinked folder."""
    from huggingface_hub import snapshot_download
    snap = Path(snapshot_download(repo))
    if (snap / "weights.safetensors").exists() or (snap / "weights.npz").exists():
        return str(snap)
    bridge = SUPPORT / "models" / repo.replace("/", "--")
    bridge.mkdir(parents=True, exist_ok=True)
    for src, dst in (("config.json", "config.json"), ("model.safetensors", "weights.safetensors")):
        link = bridge / dst
        if link.is_symlink() or link.exists():
            link.unlink()
        link.symlink_to((snap / src).resolve())
    return str(bridge)


def _load_whisper(key, repo):
    if key not in _models:
        import mlx.core as mx
        from mlx_whisper.load_models import load_model
        _models[key] = load_model(_model_dir(repo), dtype=mx.float16)
    return _models[key]


def whisper_repo():
    if os.environ.get("PLADDER_WHISPER"):
        return os.environ["PLADDER_WHISPER"]
    return TRANSLATE_REPO if translate_available() else TURBO_REPO


def whisper():
    return _load_whisper(whisper_repo(), whisper_repo())


def translate_available():
    try:
        from huggingface_hub import snapshot_download
        snapshot_download(TRANSLATE_REPO, local_files_only=True)
        return True
    except Exception:
        return False


def whisper_run(model, audio, prompt, budget, task="transcribe"):
    """One encoder pass, language chosen between Danish and English only, then a cheap decode
    (re-decoded at higher temperature only if the first try looks like a loop or garbage)."""
    import mlx.core as mx
    from mlx_whisper import audio as A, decoding as D
    mel = A.log_mel_spectrogram(audio, n_mels=model.dims.n_mels, padding=A.N_SAMPLES)
    mel = A.pad_or_trim(mel, A.N_FRAMES, axis=-2).astype(mx.float16)
    feats = model.encoder(mel[None])
    mx.eval(feats)
    _, probs = model.detect_language(feats)
    probs = probs[0] if isinstance(probs, list) else probs
    lang = "en" if probs.get("en", 0) > probs.get("da", 0) else "da"
    if task == "translate":
        lang = "da" if probs.get("da", 0) >= probs.get("en", 0) else "en"
    r = None
    for temp in (0.0, 0.2, 0.4):
        opts = D.DecodingOptions(language=lang, task=task, temperature=temp, sample_len=budget,
                                 prompt=prompt, without_timestamps=False, fp16=True)  # timestamp mode: 14.6% vs 16.0% WER on our clips
        r = D.decode(model, feats, opts)
        r = r[0] if isinstance(r, list) else r
        if r.no_speech_prob > 0.6 and r.avg_logprob < -1.0:
            return "", lang  # Whisper itself thinks nobody spoke
        if r.compression_ratio <= 2.4 and r.avg_logprob >= -1.0:
            break
    return r.text.strip(), lang


def svale():
    if "svale" not in _models:
        from parakeet_mlx import from_pretrained
        _models["svale"] = from_pretrained(str(SVALE_PATH))
    return _models["svale"]


def _sub_phrase(text, phrase, repl):
    pat = r"(?<![\wæøå])" + re.escape(phrase) + r"(?![\wæøå])"
    return re.sub(pat, lambda _: repl, text, flags=re.IGNORECASE)


UNDO_PHRASES = {"slet det", "slet det igen", "fortryd", "fortryd det", "scratch that", "undo that", "delete that"}
# Spoken punctuation/layout. Only the unambiguous Danish words; English gets new line/paragraph.
COMMANDS = [
    (r",?\s*\b(?:nyt\s?afsnit|new\s?paragraph)\b[,.!?]?\s*", "\n\n"),
    (r",?\s*\b(?:ny\s?linje|new\s?line)\b[,.!?]?\s*", "\n"),
    (r"\s*[,.]?\s*\bspørgsmålstegn\b[,.!?]?", "?"),
    (r"\s*[,.]?\s*\budråbstegn\b[,.!?]?", "!"),
    (r"\s*[,.]?\s*\bpunktum\b[,.!?]?", "."),
    (r"\s*[,.]?\s*\bkomma\b[,.]?", ","),
    (r"\s*[,.]?\s*\bkolon\b[,.]?", ":"),
]


def _ratio(a, b):
    prev = list(range(len(b) + 1))
    for i, x in enumerate(a, 1):
        cur = [i]
        for j, y in enumerate(b, 1):
            cur.append(min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (x != y)))
        prev = cur
    return 1 - prev[-1] / max(len(a), len(b), 1)


def is_undo(text):
    """The whole utterance is an undo phrase (allowing a mis-heard letter: "fortrød det")."""
    t = re.sub(r"[^\wæøå ]", "", text.lower()).strip()
    if not t or len(t.split()) > 4:
        return False
    compact = t.replace(" ", "")
    return t in UNDO_PHRASES or any(_ratio(compact, p.replace(" ", "")) >= 0.8 for p in UNDO_PHRASES)


def apply_commands(t):
    for pat, rep_ in COMMANDS:
        t = re.sub(pat, rep_, t, flags=re.IGNORECASE)
    # capitalise after a spoken line break or full stop
    t = re.sub(r"([.!?]\s+|\n)([a-zæøå])", lambda m: m.group(1) + m.group(2).upper(), t)
    t = re.sub(r"[ \t]+\n", "\n", t)
    return t.strip(" ")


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


def _is_prose(line):
    """A line someone wrote, not UI: mostly letters, no box drawing, arrows or symbols."""
    chars = [c for c in line if not c.isspace()]
    if not chars:
        return True
    if any(unicodedata.category(c) in ("So", "Sm", "Co") or "\u2190" <= c <= "\u2BFF" for c in chars):
        return False
    letters = sum(c.isalpha() for c in chars)
    return letters / len(chars) >= 0.7


def prose_context(context):
    """The prose right before the cursor, or "" when the field is a terminal, code or UI chrome.
    Whisper continues its prompt, and a prompt of box drawing and shell output makes it write
    nothing at all (measured: a full sentence came back as "Shopify nder")."""
    kept = []
    for line in reversed(context[-600:].splitlines()):
        if not _is_prose(line):
            break
        kept.append(line.strip())
    return " ".join(reversed([k for k in kept if k]))


def build_prompt(words, context):
    """Word list first, then the text right before the cursor (closest to the speech, so Whisper
    continues it: same names, same casing, mid-sentence stays mid-sentence)."""
    parts = []
    if words:
        parts.append("Ordliste: " + ", ".join(words) + ".")
    context = prose_context(context or "")
    if context:
        tail = context[-220:]
        if len(context) > 220 and " " in tail:
            tail = tail[tail.index(" ") + 1:]
        parts.append(tail.strip())
    return " ".join(parts) or None


def transcribe(pcm: np.ndarray, engine: str, task="transcribe", context="", commands=False):
    """-> (text, raw, language, command)"""
    d = load_dictionary()
    audio = np.concatenate([pcm, PAD])
    if engine == "fast" and task == "transcribe":
        if not (SVALE_PATH / "model.safetensors").exists():
            raise FileNotFoundError("Hurtig er ikke installeret: kør ./install.sh --fast")
        import mlx.core as mx
        from parakeet_mlx.audio import get_logmel
        m = svale()
        raw = m.generate(get_logmel(mx.array(audio), m.preprocessor_config))[0].text.strip()
        lang = "da"
        text = clean(raw, d, sentence_case=True)
    else:
        words = d.get("words", [])
        if task == "translate":
            # A bare list (no Danish "Ordliste:") keeps names right without pulling the output to Danish.
            prompt = (", ".join(words) + ".") if words else None
        else:
            prompt = build_prompt(words, context)
        # Nobody says more than ~6 tokens a second; cap the output so a repetition loop can't run on.
        budget = max(24, int(len(pcm) / SR * 10) + 12)
        if task == "translate":
            if not translate_available():
                raise FileNotFoundError("Oversættelse er ikke installeret: kør ./install.sh --translate")
            model = _load_whisper(TRANSLATE_REPO, TRANSLATE_REPO)  # shared with Præcis when that uses it
        else:
            model = whisper()
        if len(audio) <= 30 * SR:
            raw, lang = whisper_run(model, audio, prompt, budget, task)
            # Safety net: if the text before the cursor still derailed Whisper (far fewer words
            # than the speech holds), run once more with the word list alone and keep the fuller one.
            plain = build_prompt(words, "") if task == "transcribe" else prompt
            if prompt != plain and len(raw.split()) < 0.8 * speech_seconds(audio):
                raw2, lang2 = whisper_run(model, audio, plain, budget, task)
                if len(raw2.split()) > len(raw.split()):
                    log(f"context derailed Whisper ({raw!r}); used the word list only")
                    raw, lang = raw2, lang2
        else:  # longer than one Whisper window: the library's segment loop
            import mlx_whisper
            r = mlx_whisper.transcribe(audio, path_or_hf_repo=whisper_repo() if task == "transcribe" else TRANSLATE_REPO,
                                       initial_prompt=prompt, condition_on_previous_text=False, task=task,
                                       temperature=(0.0, 0.2, 0.4), language="da")
            raw, lang = r["text"].strip(), r.get("language")
        raw = collapse_repeats(raw)
        word_prompt = build_prompt(words, "") if task == "transcribe" else prompt
        if word_prompt and looks_like_prompt_echo(raw, word_prompt):
            raw = ""
        text = clean(raw, d, sentence_case=False)
    if not re.search(r"[\wæøå]", text):
        text = ""  # a lone "." from silence is nothing
    if commands and is_undo(raw):
        return "", raw, lang, "undo"
    if commands:
        text = apply_commands(text)
    return text, raw, lang, None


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
            self._json(200, {"ok": True, "engines": sorted(_models), "translate": translate_available()})
        else:
            self._json(404, {"error": "not found"})

    def do_POST(self):
        u = urlparse(self.path)
        if u.path != "/transcribe":
            return self._json(404, {"error": "not found"})
        q = parse_qs(u.query)
        engine = q.get("engine", ["precise"])[0]
        task = "translate" if q.get("task", [""])[0] == "translate" else "transcribe"
        commands = q.get("commands", ["0"])[0] == "1"
        context = ""
        if self.headers.get("X-Pladder-Context"):
            import base64
            try:
                context = base64.b64decode(self.headers["X-Pladder-Context"]).decode("utf-8", "replace")
            except ValueError:
                context = ""
        n = int(self.headers.get("Content-Length", "0"))
        pcm = np.frombuffer(self.rfile.read(n), np.int16).astype(np.float32) / 32768
        # Too short, or no real speech in it: nothing was said (Whisper would invent something).
        if len(pcm) < SR * 0.6 or speech_seconds(pcm) < 0.3:
            return self._json(200, {"text": "", "raw": "", "language": None, "ms": 0, "command": None})
        t = time.perf_counter()
        try:
            with lock:
                text, raw, lang, command = transcribe(pcm, engine, task, context, commands)
        except Exception as e:  # report, never crash the server
            log("transcribe failed:", repr(e))
            return self._json(500, {"error": str(e)})
        ms = round((time.perf_counter() - t) * 1000)
        log(f"{engine}{'/translate' if task == 'translate' else ''} {len(pcm)/SR:.1f}s audio -> {ms} ms "
            f"[{lang}]{' ctx' if context else ''}{' cmd=' + command if command else ''} {text[:80]!r}")
        self._json(200, {"text": text, "raw": raw, "language": lang, "ms": ms, "command": command})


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
