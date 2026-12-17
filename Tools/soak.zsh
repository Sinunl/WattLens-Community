#!/bin/zsh
# Standalone timed observation with the regular monitor and an isolated archive.
set -euo pipefail
umask 077
cd "${0:A:h:h}"
case "${1:-}" in
  --smoke) seconds=122 ;;
  --24h) seconds=86400 ;;
  --72h) seconds=259200 ;;
  *) echo "Usage: zsh Tools/soak.zsh --smoke | --24h | --72h" >&2;exit 64 ;;
esac
source Tools/target.zsh
scratch="$(mktemp -d -t wattlens-soak)"
cleanupSoak(){ [[ -d "$scratch" && "${scratch:t}" == wattlens-soak.* ]] && rm -r "$scratch"; }
trap cleanupSoak EXIT
trap 'exit 130' INT TERM
lib="${WATTLENS_BUILD_CACHE:-$scratch/lib}"
mkdir -p "$lib"
Tools/libraries.zsh "$lib"
swiftc -j 4 -swift-version 5 -Osize -whole-module-optimization -target "$wl_target" -I "$lib" "$lib"/{WhatCableCore,WhatCableDarwinBackend,NVMe,Live}.o -import-objc-header Sources/NVMe.h Sources/*.swift -D VALIDATION Tests/LongRun.swift -o "$scratch/soak"
"$scratch/soak" "$scratch" "$seconds"
