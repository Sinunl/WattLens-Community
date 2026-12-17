#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
out="$(mktemp -d "$PWD/build/validation-XXXXXX")"
lib="$PWD/build/lib"
source Tools/target.zsh
flags=(-swift-version 5 -target "$wl_target")
Tools/libraries.zsh "$lib"
swiftc $flags -D WIDGET_TEST -D WATT_WIDGET Widget/WattLensWidget.swift Sources/{Readings,Sensor,ChartStyle,Language}.swift Tests/WidgetCheck.swift -o "$lib/widget-test"
"$lib/widget-test" "$out"
entry=Tests/Validation.swift
if [[ "${1:-}" == "--navigation-only" ]]; then entry=Tests/NavigationChecks.swift; fi
if [[ "${1:-}" == "--power-chart-only" ]]; then entry=Tests/PowerChartChecks.swift; fi
if [[ "${1:-}" == "--checkup-only" ]]; then entry=Tests/ClinicChecks.swift; fi
if [[ "${1:-}" == "--background-only" ]]; then entry=Tests/Background.swift; fi
if [[ "${1:-}" == "--charts-only" ]]; then entry=Tests/ChartChecks.swift; fi
swiftc -j 5 $flags -I "$lib" "$lib/WhatCableCore.o" "$lib/WhatCableDarwinBackend.o" "$lib/NVMe.o" "$lib/Live.o" -import-objc-header Sources/NVMe.h Sources/*.swift -D VALIDATION "$entry" -o "$lib/validate"
"$lib/validate" "$out" "${1:-75}"
echo "读数、截图和测试数据库   $out"
