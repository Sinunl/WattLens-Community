#!/bin/zsh
set -euo pipefail
base="${0:A:h:h}"
[[ "$#" == 2 && -f "$1/Sources/Archive.swift" && -d "$2" ]] || exit 64
scratch="${2:A}"
cd "$1"
source Tools/target.zsh
lib="$scratch/lib"
mkdir -p "$lib"
Tools/libraries.zsh "$lib"
extra=()
if grep -q 'var dashboardCovered=' Sources/Monitor.swift;then extra=(-D WL_COVER_CHECK);fi
swiftc $extra -j 4 -swift-version 5 -Osize -whole-module-optimization -target "$wl_target" -I "$lib" "$lib"/{WhatCableCore,WhatCableDarwinBackend,NVMe,Live}.o -import-objc-header Sources/NVMe.h Sources/*.swift -D VALIDATION "$base/Tests/Workload.swift" -o "$scratch/workload"
