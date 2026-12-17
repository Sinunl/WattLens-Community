#!/usr/bin/env python3
"""Regression probes for the public archive, always using a throwaway tree."""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

SOURCE = Path(__file__).resolve().parents[1]

def verify(tree, reason=None):
    result = subprocess.run([sys.executable,"Tools/audit.py"],cwd=tree,text=True,capture_output=True)
    if reason is None and result.returncode == 0:
        return
    if reason and result.returncode and reason in result.stderr:
        return
    raise RuntimeError("Unexpected audit result for " + str(reason) + " " + result.stderr[:160])

with tempfile.TemporaryDirectory(prefix="wattlens-check-") as tmp:
    root = Path(tmp)/"Community"
    shutil.copytree(SOURCE, root, symlinks=True, ignore=shutil.ignore_patterns(".git","build","__pycache__"))
    verify(root)
    vendor = "Vendor/WhatCableCore/Resources/"
    shot = next((root/"docs/screenshots").glob("*.webp"))
    example = shot.read_bytes()
    probes = [
        (vendor+"community-vendors.tsv", b"ffff\texample\n", "generated data changed"),
        (vendor+"whatcable.db", b"synthetic", "unexpected file"),
        ("Sources/Synthetic.swift", b"SQLite format 3\0", "sensitive content"),
        ("Sources/Synthetic.swift", b"-----BEGIN "+b"PRIVATE KEY-----", "sensitive content"),
        ("NOTICE", b"synthetic change", "notice changed"),
        ("Vendor/Unexpected.swift", b"// test", "vendor inventory"),
        ("Resources/Unexpected.tsv", b"test", "unexpected table"),
        ("Resources/Unexpected.webp", example, "unreviewed type"),
        ("docs/screenshots/unlisted-zh-light.webp", example, "screenshot inventory"),
        (shot.relative_to(root), b"appended data", "invalid screenshot"),
        ("README.en.md", b'\n<img src="docs/screenshots/missing-en-light.webp">', "screenshot links"),
    ]
    for name,data,reason in probes:
        path = root/name
        before = path.read_bytes() if path.exists() else None
        path.write_bytes((before or b"")+data)
        verify(root,reason)
        if before is None:
            path.unlink()
        else:
            path.write_bytes(before)
    shot.write_bytes(example[:-1] + bytes([example[-1] ^ 1]))
    verify(root,"screenshot changed")
    shot.write_bytes(example)
    notice = root/"LICENSES/USB-IDs-BSD-3-Clause.txt"
    raw = notice.read_bytes()
    notice.unlink()
    verify(root, "missing notices")
    notice.write_bytes(raw)
    link = root/"Resources/Link.swift"
    link.symlink_to(root/"NOTICE")
    verify(root,"unsafe link")
    link.unlink()
    verify(root)
    print(len(probes)+3,"isolated rejection tests passed")
