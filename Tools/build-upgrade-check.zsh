#!/bin/zsh
# Compile the same validation entry against two local trees. Built code is test-only.
set -euo pipefail
base="${0:A:h:h}"
if [[ "$#" -ne 2 || ! -f "$1/Sources/Archive.swift" || ! -d "$2" ]]; then
  echo "Usage: $0 source-tree scratch-directory" >&2
  exit 2
fi
scratch="${2:A}"
cd "$1"
source Tools/target.zsh
lib="$scratch/lib"
mkdir -p "$lib"
Tools/libraries.zsh "$lib"
swiftc -j 5 -swift-version 5 -target "$wl_target" -I "$lib" "$lib"/{WhatCableCore,WhatCableDarwinBackend,NVMe,Live}.o -import-objc-header Sources/NVMe.h Sources/*.swift -D VALIDATION "$base/Tests/UpgradeChecks.swift" -o "$scratch/read-check"
