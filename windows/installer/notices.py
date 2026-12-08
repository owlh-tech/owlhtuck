"""Writes installer/licenses/THIRD-PARTY-NOTICES.txt: what the installer
ships that others wrote, under which licence, and the licence texts.

Run it when Qt is updated or package.cmd ships other Qt parts:

    python notices.py <stage dir> <Qt dir>

e.g. python notices.py ..\\dist\\stage C:\\Qt\\6.10.3\\msvc2022_64

It reads Qt's own SBOM (<Qt dir>\\sbom\\*.spdx.json), finds the Qt
libraries and plugins in the stage folder, follows what each is built with
and lists Qt and the third-party code inside them. The standard licence
texts come from licenses\\texts\\<SPDX id>.txt (from
github.com/spdx/license-list-data); the SBOM carries the others. The parts
that aren't Qt (Mesa, the DirectX compilers, the C++ runtime) are listed
from OTHERS below.
"""
import glob
import json
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "licenses", "THIRD-PARTY-NOTICES.txt")
TEXTS = os.path.join(HERE, "licenses", "texts")

# Shipped next to tuck-win, not from Qt's SBOM.
OTHERS = [
    ("opengl32sw.dll: Mesa 3D (llvmpipe), the software OpenGL Qt falls back on",
     "MIT AND Apache-2.0 WITH LLVM-exception",
     "Copyright (C) 1999-2007 Brian Paul and the Mesa contributors.\n"
     "Includes LLVM: Copyright (c) LLVM Project contributors."),
    ("dxcompiler.dll: Microsoft DirectX Shader Compiler",
     "NCSA", "Copyright (c) Microsoft Corporation and the LLVM contributors.\n"
     "Source: https://github.com/microsoft/DirectXShaderCompiler"),
    ("dxil.dll, d3dcompiler_47.dll: Microsoft DirectX",
     None, "Copyright (c) Microsoft Corporation. Redistributable files of the\n"
     "Windows SDK, shipped under its licence terms."),
    ("msvcp140*.dll, vcruntime140*.dll, concrt140.dll, vccorlib140.dll: Microsoft Visual C++ runtime",
     None, "Copyright (c) Microsoft Corporation. Redistributable files of\n"
     "Visual Studio, shipped under its licence terms."),
]

HEADER = """OwlhTuck for Windows: third-party notices

OwlhTuck itself is under the MIT License (LICENSE.txt, next to this file).

OwlhTuck uses Qt and ships it alongside tuck-win.exe as separate,
dynamically linked libraries (the Qt6*.dll files and the plugin folders).

Qt is Copyright (C) The Qt Company Ltd. and other contributors, used here
under the GNU Lesser General Public License version 3 (LGPL-3.0-only),
whose text is below together with the GNU GPL version 3 it builds on.
Qt's source code is available at https://download.qt.io/official_releases/qt/
(version {version}) and https://code.qt.io. You may replace the Qt
libraries in the install folder with your own build of the same version.

The Qt libraries contain code by others, and other files ship with them.
Each is listed below with its licence; the licence texts follow the list.
"""


def load(qt):
    docs = []
    for path in sorted(glob.glob(os.path.join(qt, "sbom", "*.spdx.json"))):
        with open(path, encoding="utf-8") as f:
            docs.append(json.load(f))
    return docs


def main(stage, qt):
    docs = load(qt)
    packages, extracted, deps, by_file = {}, {}, {}, {}
    for d in docs:
        for p in d["packages"]:
            packages[p["SPDXID"]] = p
        for e in d.get("hasExtractedLicensingInfos", []):
            extracted[e["licenseId"]] = e
        files = {f["SPDXID"]: f["fileName"] for f in d["files"]}
        for r in d["relationships"]:
            a, b = r["spdxElementId"], r["relatedSpdxElement"].split(":")[-1]
            if r["relationshipType"] == "DEPENDS_ON":
                deps.setdefault(a, set()).add(b)
            elif r["relationshipType"] == "CONTAINS" and b in files:
                by_file.setdefault(files[b].replace("\\", "/").lower(), set()).add(a)

    # The Qt parts in the stage folder: Qt6Core.dll is ./bin/Qt6Core.dll in
    # the SBOM, platforms/qwindows.dll ./plugins/platforms/qwindows.dll.
    roots = set()
    for path in glob.glob(os.path.join(stage, "**", "*.dll"), recursive=True):
        rel = os.path.relpath(path, stage).replace("\\", "/").lower()
        for name, pkgs in by_file.items():
            if name.endswith("/" + rel) and (rel.count("/") or name.startswith("./bin/")):
                roots |= pkgs

    seen, todo = set(), list(roots)
    while todo:
        p = todo.pop()
        if p in seen:
            continue
        seen.add(p)
        todo.extend(deps.get(p, ()))

    third = {}
    for sid in seen:
        p = packages.get(sid)
        # Libraries Qt builds in (BundledZLIB, BundledHarfbuzz, ...) and the
        # code its modules carry (Gui_Attribution_md4c, ...). Platform's are
        # CMake helpers for building, not in any library.
        if not p or p["name"].startswith("Platform_"):
            continue
        if "_Attribution_" in p["name"]:
            name = p["name"].split("_Attribution_", 1)[1]
        elif re.fullmatch(r"Bundled[A-Za-z0-9]+", p["name"]):
            name = p["name"][len("Bundled"):]
        else:
            continue
        lic = p.get("licenseConcluded") or p.get("licenseDeclared") or "NOASSERTION"
        key = (name, p.get("versionInfo") or "")
        third[key] = (lic, (p.get("copyrightText") or "").strip())

    version = next((p.get("versionInfo") for p in packages.values() if p["name"] == "Core"), "")
    out = [HEADER.format(version=version)]
    ids = {"LGPL-3.0-only", "GPL-3.0-only"}

    def entry(title, lic, copyright):
        out.append("-" * 72)
        out.append(title)
        if lic:
            out.append("Licence: " + lic)
            ids.update(re.findall(r"[A-Za-z0-9.+-]+", lic.replace("(", " ").replace(")", " ")))
        if copyright and copyright != "NOASSERTION":
            out.append(copyright)
        out.append("")

    for (name, ver), (lic, copyright) in sorted(third.items(), key=lambda kv: kv[0][0].lower()):
        entry(name + (" " + ver if ver else ""), lic, copyright)
    for title, lic, copyright in OTHERS:
        entry(title, lic, copyright)

    ids -= {"AND", "OR", "WITH", "NOASSERTION", "NONE"}
    missing = []
    out.append("=" * 72)
    out.append("Licence texts")
    out.append("=" * 72)
    out.append("")
    for lid in sorted(ids, key=str.lower):
        text = None
        if lid in extracted:
            text = extracted[lid].get("extractedText")
        else:
            path = os.path.join(TEXTS, lid + ".txt")
            if os.path.exists(path):
                with open(path, encoding="utf-8") as f:
                    text = f.read()
        if not text:
            missing.append(lid)
            continue
        out.append("-" * 72)
        out.append(lid)
        out.append("-" * 72)
        out.append(text.strip())
        out.append("")

    with open(OUT, "w", encoding="utf-8", newline="\r\n") as f:
        f.write("\n".join(out) + "\n")
    print(f"{len(third)} components, {len(ids) - len(missing)} licence texts -> {OUT}")
    if missing:
        print("missing licence texts (put them in licenses/texts):", " ".join(sorted(missing)))
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1], sys.argv[2]))
