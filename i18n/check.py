#!/usr/bin/env python3
"""The one set of translations, checked against the code of every platform.

    python i18n/check.py           what each language file lacks or no longer needs
    python i18n/check.py --sync    rewrite the files: new texts added (empty, so
                                   they show in English), unused ones dropped,
                                   in the order the code has them
    python i18n/check.py --list    every text the code has, one per line

Exit code 1 when a file lacks a text, holds one the code no longer has, or a
translation's placeholders (%1, %2 ...) differ from its English text's.
An empty translation is reported but is not an error: it shows in English.

See README.md beside this file.
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
HERE = Path(__file__).resolve().parent

# Where each platform keeps its texts, and how a text is marked there. Every
# pattern's first group is one or more string literals (C++ joins adjacent
# ones), an optional `note` group is the comment that tells two meanings of
# one English text apart.
LIT = r'"(?:[^"\\\n]|\\.)*"'
LITS = rf'({LIT}(?:\s*{LIT})*)'
NOTE = rf'(?:\s*,\s*(?P<note>{LIT}))?'
PLATFORMS = {
    "windows": {
        "dirs": ["windows/qml", "windows/src", "windows/pocket/qml", "windows/pocket/src"],
        "files": ["*.qml", "*.js", "*.cpp", "*.h"],
        "patterns": [
            rf'\bqsTr\(\s*{LITS}{NOTE}',
            rf'\btr\(\s*{LITS}{NOTE}',
            rf'\bQT_TR_NOOP\(\s*{LITS}',
            rf'\btranslate\(\s*{LIT}\s*,\s*{LITS}{NOTE}',
            rf'\bQT_TRANSLATE_NOOP\(\s*{LIT}\s*,\s*{LITS}',
        ],
    },
    # The Mac app marks a text with L("..."), see README.md.
    "macos": {
        "dirs": ["macos/Sources"],
        "files": ["*.swift"],
        "patterns": [rf'\bL\(\s*{LITS}{NOTE}'],
    },
}


def unquote(lits):
    out = []
    for m in re.finditer(LIT, lits):
        out.append(json.loads(m.group(0).replace("\\'", "'")))
    return "".join(out)


def texts():
    """{ text: "first/file.qml" } in the order the code has them."""
    found = {}
    for name, p in PLATFORMS.items():
        pats = [re.compile(x) for x in p["patterns"]]
        for d in p["dirs"]:
            base = ROOT / d
            if not base.is_dir():
                continue
            paths = sorted(f for g in p["files"] for f in base.rglob(g))
            for f in paths:
                src = f.read_text(encoding="utf-8", errors="replace")
                hits = []
                for pat in pats:
                    for m in pat.finditer(src):
                        try:
                            text = unquote(m.group(1))
                            note = m.groupdict().get("note")
                            if note:
                                text += " @" + unquote(note)
                        except ValueError:
                            print(f"{f.relative_to(ROOT)}: can't read {m.group(0)!r}", file=sys.stderr)
                            continue
                        hits.append((m.start(), text))
                for _, text in sorted(hits):
                    if text:
                        found.setdefault(text, f.relative_to(ROOT).as_posix())
    return found


def placeholders(s):
    return sorted(set(re.findall(r"%\d+", s)))


def main():
    sync = "--sync" in sys.argv
    found = texts()
    if "--list" in sys.argv:
        for t in found:
            print(json.dumps(t, ensure_ascii=False))
        return 0
    langs = json.loads((HERE / "languages.json").read_text(encoding="utf-8"))
    bad = False
    print(f"{len(found)} texts in the code")
    for lang in langs:
        code = lang["code"]
        if code == "en":
            continue
        path = HERE / f"{code}.json"
        have = json.loads(path.read_text(encoding="utf-8")) if path.exists() else {}
        missing = [t for t in found if t not in have]
        unused = [t for t in have if t not in found]
        empty = [t for t in found if t in have and not have[t]]
        wrong = [t for t in found if have.get(t) and placeholders(have[t]) != placeholders(t.split(" @")[0])]
        if sync:
            out = {t: have.get(t, "") for t in found}
            # open() and not write_text(..., newline=): the Python that comes with macOS is 3.9
            with open(path, "w", encoding="utf-8", newline="\n") as fh:
                fh.write(json.dumps(out, ensure_ascii=False, indent=2) + "\n")
            print(f"{code}: written, {len(missing)} added, {len(unused)} dropped, "
                  f"{len([t for t in out if not out[t]])} without a translation")
        else:
            print(f"{code}: {len(missing)} missing, {len(unused)} unused, {len(empty)} without a translation")
            for t in missing:
                print(f"  missing ({found[t]}): {json.dumps(t, ensure_ascii=False)}")
            for t in unused:
                print(f"  unused: {json.dumps(t, ensure_ascii=False)}")
            for t in empty:
                print(f"  no translation ({found[t]}): {json.dumps(t, ensure_ascii=False)}")
            bad = bad or bool(missing or unused)
        for t in wrong:
            print(f"  placeholders differ: {json.dumps(t, ensure_ascii=False)} -> {json.dumps(have[t], ensure_ascii=False)}")
        bad = bad or bool(wrong)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
