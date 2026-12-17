#!/usr/bin/env python3
"""Review the public WhatCable modules against an independently obtained git checkout."""
import argparse
import collections
import hashlib
import json
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PIN = "18d6ad0c828c102524ccba4db4e38d772f1df811"
LOCK = ROOT / "docs/vendor.lock.json"
PREFIXES = ["Sources/WhatCableCore", "Sources/WhatCableDarwinBackend"]
EXTRAS = {
    "WhatCableCore/WattLensResources.swift": "WattLens / Apache-2.0",
    "WhatCableCore/Resources/community-vendors.tsv": "usb.ids / BSD-3-Clause",
    "WhatCableCore/Display/EDIDTimingTables.generated.swift": "edid-decode / MIT",
}
OMITTED = {"WhatCableCore/" + name for name in [
    "Resources/whatcable.db", "Resources/usbif-vendors.tsv", "Cable/CableReport.swift",
    "Database/EmarkerSilicon.swift", "Output/JSONFormatter.swift", "Diagnostic/DiagnosticFixtures.swift",
]}

def digest(data):
    return hashlib.sha256(data).hexdigest()

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("checkout", type=Path, help="Local upstream git repository containing the pinned commit")
    parser.add_argument("--write", action="store_true", help="Regenerate after manual review. Never used by CI.")
    args = parser.parse_args()
    def git(*parts):
        return subprocess.check_output(["git", "-C", str(args.checkout), *parts])
    if git("rev-parse", PIN + "^{commit}").decode().strip() != PIN:
        raise SystemExit("Missing pinned revision")
    paths = git("ls-tree", "-r", "--name-only", PIN, "--", *PREFIXES, "LICENSE", "THIRD_PARTY_NOTICES.md")
    files = {line.removeprefix("Sources/"):line for line in paths.decode().splitlines()}
    if any(name.rsplit("/", 1)[-1].startswith("LICENSE") and name != "LICENSE" for name in files):
        raise SystemExit("Nested license needs review")
    actual = {str(p.relative_to(ROOT/"Vendor")):p for p in (ROOT/"Vendor").rglob("*") if p.is_file()}
    if set(files) - actual.keys() != OMITTED or set(actual) - files.keys() != EXTRAS.keys() - files.keys():
        raise SystemExit("Unexpected additions or exclusions")
    rows = {}
    for name, p in sorted(actual.items()):
        value = digest(p.read_bytes())
        original = digest(git("show", PIN + ":" + files[name])) if name in files else None
        kind = EXTRAS.get(name, "upstream" if original == value else "adapted")
        if name in ("LICENSE", "THIRD_PARTY_NOTICES.md") and kind != "upstream":
            raise SystemExit("Upstream notices must match exactly")
        rows["Vendor/" + name] = {"source": kind, "sha256": value}
        if original and original != value:
            rows["Vendor/" + name]["originalSha256"] = original
    result = {"commit": PIN, "omitted": sorted(OMITTED), "files": rows}
    if args.write:
        LOCK.write_text(json.dumps(result, ensure_ascii=False, indent=2) + "\n")
    elif json.loads(LOCK.read_text()) != result:
        raise SystemExit("Does not match reviewed vendor.lock.json")
    print("WhatCable", PIN, dict(collections.Counter(r["source"] for r in rows.values())))

if __name__ == "__main__":
    main()
