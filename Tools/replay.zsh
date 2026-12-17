#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
source Tools/target.zsh
lib="${WATTLENS_BUILD_CACHE:-$PWD/build/lib}"
mkdir -p "$lib"
Tools/libraries.zsh "$lib"
swiftc -j 4 -swift-version 5 -target "$wl_target" -I "$lib" "$lib"/{WhatCableCore,WhatCableDarwinBackend,NVMe,Live}.o -import-objc-header Sources/NVMe.h Sources/{Release,Language,Readings,History,Hardware,Rails,Sensor,Insights,Connections,ChargerBook,ShareReport,TrendStore,Ports,RecordStore,Archive,Storage,Diagnostics,Live,Journal}.swift Tests/Replay.swift -o "$lib/replay"
"$lib/replay"
