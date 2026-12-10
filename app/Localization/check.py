#!/usr/bin/env python3
"""Fails (exit 1) when a string the app shows has no translation in a language file.
Keys are the Danish source strings passed to L("...") in app/Sources."""
import json, re, sys
from pathlib import Path

HERE = Path(__file__).parent
SRC = HERE.parent / "Sources"
LANGS = ["en", "sv", "nb", "de"]
CALL = re.compile(r'\bL\(\s*"((?:[^"\\]|\\.)*)"')
TERNARY = re.compile(r'\bL\(\s*h < 5 \? (.*?)\)\n', re.S)  # the greeting picks one of several literals


def keys():
    found = set()
    for f in sorted(SRC.glob("*.swift")):
        text = f.read_text(encoding="utf-8")
        for m in CALL.finditer(text):
            found.add(m.group(1).encode().decode("unicode_escape").encode("latin-1").decode("utf-8"))
        for m in TERNARY.finditer(text):
            for lit in re.findall(r'"((?:[^"\\]|\\.)*)"', m.group(1)):
                found.add(lit)
    return found


def main():
    need = keys()
    bad = False
    for lang in LANGS:
        path = HERE / f"{lang}.json"
        table = json.loads(path.read_text(encoding="utf-8")) if path.exists() else {}
        missing = sorted(need - table.keys())
        unused = sorted(table.keys() - need)
        for k in missing:
            print(f"{lang}: missing  {k!r}")
            bad = True
        for k in unused:
            print(f"{lang}: unused   {k!r}")
        for k, v in table.items():
            if k.count("%@") != v.count("%@"):
                print(f"{lang}: placeholder mismatch in {k!r}")
                bad = True
    print(f"{len(need)} strings, {len(LANGS)} languages: {'FAIL' if bad else 'ok'}")
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
