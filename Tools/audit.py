#!/usr/bin/env python3
"""Check the source tree and packaged app against the reviewed file lists."""
import argparse
import hashlib
import json
import os
import plistlib
import re
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PREFIX = "Vendor/WhatCableCore/Resources/"
FORBIDDEN = re.compile(
    rb"/[U]sers/[^/\s]+/|/var/folders/[a-z0-9]{2}/|-----BEGIN [A-Z ]*PRIVATE KEY-----"
    rb"|(?:github_pat_|gh[pousr]_|sk_live_|sk-proj-)[A-Za-z0-9_-]{16,}"
    rb"|(?:AKIA|ASIA)[A-Z0-9]{16}|xox[baprs]-[a-zA-Z0-9-]{12,}"
    rb"|(?:https?|ssh)://[^/\s@:]+:[^/\s]+@"
    rb"|(?i:\b(?!00000000-0000-0000-0000-000000000000)[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}\b)"
    rb"|SQLite format 3\x00|WLLicense(?:PublicKey|Mode)|WattLens[ ]Preview|Watt[P]ortal"
)
DATA = re.compile(r"\.(?:db|sqlite3?|csv|log|bak|pem|p8|key|p12|pfx|crt|mobileprovision|priv|env|dmg|zip|bundle|wattlens)(?:$|[-.])", re.I)
SOURCE_TYPES = set(".c .h .m .swift .command .zsh .py .plist .entitlements .strings .stringsdict .md .yml .yaml .json .txt .tsv".split())
SPECIAL = {"LICENSE", "NOTICE", ".gitignore", ".gitattributes", ".mailmap", "Vendor/LICENSE"}
SCREENSHOT = re.compile(r"docs/screenshots/[a-z-]+-(zh|en)-(light|dark)\.webp")
NOTICE_FILES = {"LICENSE","NOTICE","THIRD_PARTY_NOTICES.md","Vendor/LICENSE","Vendor/THIRD_PARTY_NOTICES.md",
                "LICENSES/Sparkle-2.11.0.txt","LICENSES/edid-decode-MIT.txt","LICENSES/USB-IDs-BSD-3-Clause.txt"}

def require(ok, reason):
    if not ok:
        raise SystemExit("Audit failed: " + reason)

def digest(p):
    return hashlib.sha256(p.read_bytes()).hexdigest()

def walk(root, source=False):
    for directory, dirs, files in os.walk(root):
        parent = Path(directory)
        if source and root == parent:
            dirs[:] = [name for name in dirs if name not in (".git","build")]
        for name in dirs + files:
            p = parent / name
            rel = p.relative_to(root).as_posix()
            if p.is_symlink():
                require(not source and p.resolve(strict=True).is_relative_to(root), "unsafe link " + rel)
                continue
            if p.is_dir():
                require(not name.endswith((".app",".framework",".xcframework")) or not source, rel)
                continue
            require(p.is_file() and not DATA.search(name) and not name.startswith(".env"), "unexpected file " + rel)
            raw = p.read_bytes()
            require(not FORBIDDEN.search(raw), "sensitive content in " + rel)
            if source and SCREENSHOT.fullmatch(rel):
                # The screenshot encoder emits one lossless image with no metadata.
                size = int.from_bytes(raw[16:20], "little")
                require(raw[:4] == b"RIFF" and raw[8:16] == b"WEBPVP8L" and raw[20:21] == b"\x2f"
                        and int.from_bytes(raw[4:8], "little") == len(raw)-8
                        and 20 + size + size % 2 == len(raw) < 2_000_000, "invalid screenshot " + rel)
            elif source:
                require(rel in SPECIAL or p.suffix in SOURCE_TYPES, "unreviewed type " + rel)
                require(len(raw) < 2_000_000 and b"\0" not in raw, "binary or oversized source " + rel)
                raw.decode("utf-8")
                if p.suffix == ".tsv":
                    require(rel == PREFIX+"community-vendors.tsv","unexpected table " + rel)
            yield rel

def audit_screenshots(seen):
    images = {p for p in seen if SCREENSHOT.fullmatch(p)}
    reviewed = json.loads((ROOT/"docs/screenshots.lock.json").read_text())
    require(images and images == set(reviewed), "screenshot inventory")
    for path in images:
        require(digest(ROOT/path) == reviewed[path], "screenshot changed " + path)
    for name, language in [("README.md", "zh"), ("README.en.md", "en")]:
        links = re.findall(r'\b(?:src|srcset)="(docs/screenshots/[^"]+)"', (ROOT/name).read_text())
        expected = {p for p in images if SCREENSHOT.fullmatch(p).group(1) == language}
        require(expected and sorted(links) == sorted(expected), name + " screenshot links")

def audit_source():
    seen = set(walk(ROOT, True))
    if (ROOT/".git").exists():
        tracked = subprocess.check_output(["git","ls-files","-z"], cwd=ROOT).decode().split("\0")
        require(all(p in seen for p in tracked if p), "hidden, missing or ignored file in git index")
    lock = json.loads((ROOT/"docs/vendor.lock.json").read_text())
    require(lock["commit"] == "18d6ad0c828c102524ccba4db4e38d772f1df811", "upstream revision")
    vendor = {p for p in seen if p.startswith("Vendor/")}
    require(vendor == set(lock["files"]), "vendor inventory changed")
    for name, entry in lock["files"].items():
        require(digest(ROOT/name) == entry["sha256"], "upstream or generated data changed " + name)
    legal = json.loads((ROOT/"docs/notices.lock.json").read_text())
    require(set(legal)==NOTICE_FILES and not (NOTICE_FILES-seen), "missing notices")
    for name, sha in legal.items():
        require(digest(ROOT/name)==sha, "notice changed " + name)
    require({p for p in seen if p.startswith("LICENSES/")} == {p for p in legal if p.startswith("LICENSES/")}, "notice inventory")
    require((ROOT/"Resources/Info.plist").exists(), "application metadata")
    info = plistlib.loads((ROOT/"Resources/Info.plist").read_bytes())
    ext = plistlib.loads((ROOT/"Widget/Info.plist").read_bytes())
    require(info["WLChannel"]=="community" and not info["WLOrigin"] and info["CFBundleIdentifier"].endswith(".community"),"source channel")
    require(ext["CFBundleIdentifier"]==info["CFBundleIdentifier"]+".widget","widget ID")
    require(info["LSMinimumSystemVersion"]==ext["LSMinimumSystemVersion"]=="13.0","deployment targets")
    for key in ["CFBundleVersion","CFBundleShortVersionString"]:
        require(info[key]==ext[key],key)
    for name in ["README.md","README.en.md","SECURITY.md","CONTRIBUTING.md","PRIVACY.md","CHANGELOG.md",
                 "docs/DEPENDENCIES.md","docs/RELEASING.md","docs/sbom.cdx.json","docs/screenshots.lock.json","build.command"]:
        require(name in seen,"missing " + name)
    audit_screenshots(seen)
    bom = json.loads((ROOT/"docs/sbom.cdx.json").read_text())
    require(bom["metadata"]["component"]["version"]==info["CFBundleShortVersionString"],"SBOM version")
    items = {item["bom-ref"]:item for item in bom["components"]}
    require(set(items)=={"wc","ed-port","ed-table","vid","sparkle"},"SBOM components")
    require(bom["metadata"]["component"]["properties"][0]["value"]==info["CFBundleVersion"],"SBOM build")
    for key,filename in [("vid",PREFIX+"community-vendors.tsv"),("ed-table","Vendor/WhatCableCore/Display/EDIDTimingTables.generated.swift")]:
        require(items[key]["hashes"][0]["content"]==digest(ROOT/filename),"SBOM hash " + key)
    fetch = (ROOT/"Tools/fetch-updates.zsh").read_text()
    kit = items["sparkle"]["externalReferences"][1]
    require(kit["url"] in fetch and kit["hashes"][0]["content"] in fetch,"Sparkle pin")
    for name in sorted(p for p in seen if p.endswith(".md")):
        for link in re.findall(r"\]\(([^) ]+)\)", (ROOT/name).read_text()):
            if "://" not in link and not link.startswith("#"):
                dest = ((ROOT/name).parent/link.split("#")[0]).resolve()
                require(dest.is_relative_to(ROOT) and dest.exists(),name+" broken link "+link)
    print(f"Source OK: {len(seen)} files, {len(vendor)} vendor files, {len(legal)} notices")
    return info, vendor

def audit_app(app, info, vendor):
    app = app.resolve(strict=True)
    bundle = app/"Contents"
    resources = bundle/"Resources"
    packaged = set(walk(app))
    for name in packaged:
        if name.endswith(".tsv"):
            require(name=="Contents/Resources/PortData.bundle/Contents/Resources/community-vendors.tsv",name)
    require((resources/"PRIVACY.md").read_bytes()==(ROOT/"PRIVACY.md").read_bytes(),"privacy notice")
    folder = resources/"Licenses"
    require(set(walk(folder))==NOTICE_FILES,"packaged notice inventory")
    for name in NOTICE_FILES:
        require((folder/name).read_bytes()==(ROOT/name).read_bytes(),"packaged notice " + name)
    table = resources/"PortData.bundle/Contents/Resources"
    expected = {name.removeprefix(PREFIX) for name in vendor if name.startswith(PREFIX)}
    require(set(walk(table))==expected, "port resource inventory")
    for name in expected:
        require(digest(table/name)==digest(ROOT/PREFIX/name), "port resource " + name)
    actual = plistlib.loads((bundle/"Info.plist").read_bytes())
    widget = plistlib.loads((bundle/"PlugIns/WattLensWidget.appex/Contents/Info.plist").read_bytes())
    for field in ["CFBundleVersion", "CFBundleShortVersionString", "LSMinimumSystemVersion"]:
        require(actual[field]==widget[field]==info[field],"packaged version " + field)
    bid = actual["CFBundleIdentifier"]
    require(actual["WLChannel"]=="community" and bid.endswith(".community") and widget["CFBundleIdentifier"]==bid+".widget","packaged channel")
    sparkle = (bundle/"Frameworks/Sparkle.framework").exists()
    require(sparkle==bool(actual.get("SUFeedURL")),"updater configuration")
    if sparkle:
        require(actual["SUFeedURL"]==actual["WLOrigin"]+"/releases/community/appcast.xml" and actual["WLOrigin"].startswith("https://"),"feed URL")
        require(all(actual.get(k) is True for k in ("SURequireSignedFeed","SURequireFeedBundleIdentifier","SUVerifyUpdateBeforeExtraction")), "feed protection")
        require(actual.get("SUSendProfileInfo") is False and actual.get("SUEnableAutomaticChecks") is False, "updater privacy")
    else:
        require(not actual.get("WLOrigin") and not actual.get("SUPublicEDKey"),"unexpected online configuration")
    require((bundle/"Helpers/wattlens").resolve()==bundle/"MacOS/WattLens","CLI link")
    subprocess.run(["codesign","--verify","--deep","--strict",app],check=True)
    print(f"App OK: build {actual['CFBundleVersion']}, {len(expected)} port resources, Sparkle={sparkle}")

if __name__ == "__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app",type=Path)
    args=parser.parse_args()
    source=audit_source()
    if args.app:
        audit_app(args.app, *source)
