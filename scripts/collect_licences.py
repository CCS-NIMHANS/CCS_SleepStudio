#!/usr/bin/env python3
"""Writes analyseNidra/assets/models/THIRD_PARTY_LICENSES.txt, which is shipped with every installer.

Usage: python3 scripts/collect_licences.py scripts/licences
The folder holds one text file per ported or bundled project, named "<project>.txt".
Licence texts of the Rust libraries are read from the local Cargo sources.
Licences of the Flutter packages are added to the app by Flutter itself.
"""
import collections
import json
import pathlib
import subprocess
import sys

if len(sys.argv) != 2:
    sys.exit(__doc__)
root = pathlib.Path(__file__).resolve().parent.parent
rule = "=" * 78
out = [
    "Licences of software used in CCS Sleep Studio",
    "See THIRD_PARTY_NOTICES.md in the source repository for how each part is used.",
    rule, "CCS Sleep Studio", rule, (root / "LICENSE").read_text(encoding="utf-8").strip(),
]
for f in sorted(pathlib.Path(sys.argv[1]).glob("*.txt"), key=lambda p: p.name.lower()):
    out += [rule, f.stem, rule, f.read_text(encoding="utf-8").strip()]

texts = collections.defaultdict(set)
missing = set()
for crate in ("analyseNidra", "bridge"):
    meta = json.loads(subprocess.check_output(
        ["cargo", "metadata", "--format-version", "1", "--locked"], cwd=root / crate))
    used = {n["id"] for n in meta["resolve"]["nodes"]}
    for p in meta["packages"]:
        if p["id"] not in used or p["source"] is None:
            continue
        name = f'{p["name"]} {p["version"]} ({p["license"] or "see file"})'
        files = [f for f in pathlib.Path(p["manifest_path"]).parent.iterdir()
                 if f.is_file() and f.name.upper().startswith(("LICENSE", "LICENCE", "COPYING", "NOTICE", "UNLICENSE"))]
        if not files:
            missing.add(f'{name}  {p["repository"] or ""}')
        for f in files:
            texts[f.read_text(encoding="utf-8", errors="replace").strip()].add(name)
for text, names in sorted(texts.items(), key=lambda x: sorted(x[1])[0].lower()):
    out += [rule, "Rust libraries:\n" + "\n".join(sorted(names)), rule, text]
if missing:
    out += [rule, "Rust libraries published without a licence file (licence as declared by the authors):", rule,
            "\n".join(sorted(missing))]
target = root / "analyseNidra/assets/models/THIRD_PARTY_LICENSES.txt"
target.write_text("\n\n".join(out) + "\n", encoding="utf-8")
print(target, target.stat().st_size, "bytes;", len(texts), "texts;", len(missing), "without file")
