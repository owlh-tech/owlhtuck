#!/usr/bin/env python3
"""Generates src/core/emoji.json, the emoji picker's data.

Inputs: Unicode's emoji-test.txt (which emoji exist, their order and group)
and CLDR's English annotations (names and keywords). Only fully-qualified
emoji are kept, without skin-tone variants and without the Component group
(skin tones and hair styles on their own), so the picker shows each emoji
once, in the form Windows draws.

Usage:
    python gen.py                       download the pinned versions below
    python gen.py EMOJI_TEST EN_XML EN_DERIVED_XML [--version TEXT]
                                        use local copies, for offline runs

Writes compact JSON:
    {"version": "...", "groups": [...], "emoji": [[text, name, group, [keywords]], ...]}

The inputs are data and are only ever parsed. Python standard library only.
"""

import argparse
import json
import os
import re
import sys
import urllib.request
import xml.etree.ElementTree as ET

# Emoji 17.0 is the newest version whose every new code point Segoe UI Emoji
# on Windows 11 draws (checked against the font's cmap); 18.0 shows as boxes.
# CLDR 48 is the first release with English annotations for 17.0.
EMOJI_VERSION = "17.0"
CLDR_RELEASE = "release-48"

EMOJI_TEST_URL = "https://unicode.org/Public/17.0.0/emoji/emoji-test.txt"
CLDR_BASE = "https://raw.githubusercontent.com/unicode-org/cldr/" + CLDR_RELEASE + "/common/"
EN_URL = CLDR_BASE + "annotations/en.xml"
EN_DERIVED_URL = CLDR_BASE + "annotationsDerived/en.xml"

SKIN_TONES = set(range(0x1F3FB, 0x1F400))
SKIPPED_GROUPS = {"Component"}

LINE = re.compile(r"^([0-9A-Fa-f ]+?)\s*;\s*([a-z-]+)\s*#\s*\S+\s+E\d+\.\d+\s+(.+?)\s*$")

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.normpath(os.path.join(HERE, "..", "..", "src", "core", "emoji.json"))


def fetch(url):
    with urllib.request.urlopen(url, timeout=60) as r:
        return r.read().decode("utf-8")


def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def parse_emoji_test(text):
    """Yields (emoji, emoji-test name, group) in file order."""
    group = None
    for raw in text.splitlines():
        if raw.startswith("# group:"):
            group = raw[len("# group:"):].strip()
            continue
        m = LINE.match(raw)
        if not m or group is None or group in SKIPPED_GROUPS:
            continue
        cps, status, name = m.groups()
        if status != "fully-qualified":
            continue
        points = [int(p, 16) for p in cps.split()]
        if any(p in SKIN_TONES for p in points):
            continue
        yield "".join(chr(p) for p in points), name, group


def parse_annotations(texts):
    """CLDR keys drop the emoji variation selector (U+FE0F), so this does too."""
    names, keywords = {}, {}
    for text in texts:
        root = ET.fromstring(text)
        for a in root.iter("annotation"):
            cp = a.get("cp")
            body = (a.text or "").strip()
            if not cp or not body:
                continue
            key = cp.replace("️", "")
            if a.get("type") == "tts":
                names.setdefault(key, body)
            else:
                keywords.setdefault(key, [k.strip() for k in body.split("|") if k.strip()])
    return names, keywords


def words(s):
    return set(re.findall(r"[^\W_]+", s.lower()))


def build(emoji_test, annotation_texts, version):
    names, keywords = parse_annotations(annotation_texts)
    groups, rows = [], []
    for text, test_name, group in parse_emoji_test(emoji_test):
        if group not in groups:
            groups.append(group)
        key = text.replace("️", "")
        name = names.get(key, test_name)
        name_words = words(name)
        kept, seen = [], set()
        for k in keywords.get(key, []):
            k = k.lower()
            # A keyword that only repeats the name adds nothing to search.
            if k in seen or k == name.lower() or words(k) <= name_words:
                continue
            seen.add(k)
            kept.append(k)
        rows.append([text, name, groups.index(group), kept])
    return {"version": version, "groups": groups, "emoji": rows}


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("files", nargs="*", help="emoji-test.txt, annotations/en.xml, annotationsDerived/en.xml")
    ap.add_argument("--version", help="the version text written to the JSON")
    ap.add_argument("--out", default=OUT)
    args = ap.parse_args()

    if args.files:
        if len(args.files) != 3:
            ap.error("pass all three files or none")
        test, en, derived = (read(p) for p in args.files)
    else:
        test, en, derived = fetch(EMOJI_TEST_URL), fetch(EN_URL), fetch(EN_DERIVED_URL)

    version = args.version
    if not version:
        m = re.search(r"^# Version:\s*(\S+)", test, re.M)
        version = "Emoji %s, CLDR %s" % (m.group(1) if m else EMOJI_VERSION, CLDR_RELEASE.split("-")[-1])

    data = build(test, [en, derived], version)
    with open(args.out, "w", encoding="utf-8", newline="\n") as f:
        json.dump(data, f, ensure_ascii=False, separators=(",", ":"))
        f.write("\n")
    print("%d emoji in %d groups, %s -> %s" % (len(data["emoji"]), len(data["groups"]), version, args.out))


if __name__ == "__main__":
    sys.exit(main())
