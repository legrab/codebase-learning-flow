#!/usr/bin/env python3
"""Refresh manifest sizes and include every shipped extension source file."""

from pathlib import Path

from check_manifest import ROOT, check_manifest


manifest = ROOT / "MANIFEST.txt"
existing = {
    line.rsplit("\t", 1)[0]
    for line in manifest.read_text(encoding="utf-8").splitlines()
    if line.strip()
}
existing = {relative for relative in existing if (ROOT / relative).is_file()}
extension_files = {
    path.relative_to(ROOT).as_posix()
    for path in (ROOT / "sample" / "extensions").rglob("*")
    if path.is_file()
}
entries = sorted(existing | extension_files)
manifest.write_bytes(
    "".join(f"{relative}\t{(ROOT / relative).stat().st_size}\n" for relative in entries).encode("utf-8")
)
check_manifest()
