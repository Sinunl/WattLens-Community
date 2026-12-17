#!/bin/zsh
set -euo pipefail
out="${1:-${0:A:h}/build}"
out="${out:a}"
cd "${0:A:h}"
python3 Tools/audit.py
mkdir -p "$out"
# File Provider can stamp FinderInfo onto .app directories in Documents before signing.
tmp="$(mktemp -d -t wattlens-build)"
cleanupWattLensBuild() { rm -rf "$tmp"; }
trap cleanupWattLensBuild EXIT
signing="${WATTLENS_SIGN_IDENTITY:--}"
source Tools/distribution.zsh
mkdir -p "$tmp/AppIcon.iconset"
source Tools/target.zsh
flags=(-swift-version 5 -target "$wl_target")
swiftc $flags Sources/Language.swift Sources/Readings.swift Sources/Hardware.swift Sources/History.swift Tests/Logic.swift -o "$tmp/tests"
"$tmp/tests"
plutil -lint Resources/Info.plist Widget/Info.plist Widget/Widget.entitlements
lib="$tmp/lib"
if [[ -n "${WATTLENS_BUILD_CACHE:-}" ]]; then lib="$WATTLENS_BUILD_CACHE"; fi
Tools/libraries.zsh "$lib"
libraries=(-I "$lib" "$lib/WhatCableCore.o" "$lib/WhatCableDarwinBackend.o" "$lib/NVMe.o" "$lib/Live.o" -import-objc-header Sources/NVMe.h)
swiftc $flags $libraries Sources/{Release,Language,Readings,History,Hardware,Rails,Sensor,Insights,Connections,ChargerBook,ShareReport,TrendStore,Ports,RecordStore,Archive,Storage,Diagnostics,Live,Journal}.swift Tests/Advanced.swift Tests/DiskScan.swift Tests/ReleaseChecks.swift -o "$tmp/advanced"
ditto --norsrc --noextattr "$lib/PortData.bundle" "$tmp/PortData.bundle"
"$tmp/advanced"
notices="$app/Contents/Resources/Licenses"
mkdir -p "$notices/Vendor" "$notices/LICENSES"
cp -X LICENSE NOTICE THIRD_PARTY_NOTICES.md "$notices/"
cp -X LICENSES/{USB-IDs-BSD-3-Clause,edid-decode-MIT,Sparkle-2.11.0}.txt "$notices/LICENSES/"
cp -X Vendor/{LICENSE,THIRD_PARTY_NOTICES.md} "$notices/Vendor/"
cp -X PRIVACY.md "$app/Contents/Resources/PRIVACY.md"
ditto --norsrc --noextattr "$lib/PortData.bundle" "$app/Contents/Resources/PortData.bundle"
mkdir -p "$app/Contents/Helpers" "$ext/Contents/MacOS"
plutil -lint Resources/en.lproj/*.strings
for target in "$app" "$ext"; do
    ditto --norsrc --noextattr Resources/en.lproj "$target/Contents/Resources/en.lproj"
done
swiftc $flags -parse-as-library -application-extension -D WATT_WIDGET -Osize Widget/WattLensWidget.swift Sources/{Language,Readings,Sensor,ChartStyle}.swift -o "$ext/Contents/MacOS/WattLensWidget"
codesign --force --sign "$signing" $signopts --entitlements Widget/Widget.entitlements "$ext"

swift Tools/Icon.swift "$tmp/AppIcon.iconset"
iconutil -c icns -o "$app/Contents/Resources/AppIcon.icns" "$tmp/AppIcon.iconset"
# Pass the App Intents protocol list to the frontend directly. Xcode 26
# does not recognize the Swift driver's newer -const-gather-protocols-list.
swiftc $flags $libraries $updateflags -Osize -whole-module-optimization -module-name WattLens \
    -Xfrontend -const-gather-protocols-file -Xfrontend "$PWD/Tools/Intents.json" \
    -emit-const-values-path "$tmp/intents.swiftconstvalues" \
    Sources/*.swift -o "$app/Contents/MacOS/WattLens"
zsh Tools/intents.zsh "$tmp" "$app/Contents/Resources"
ln -s ../MacOS/WattLens "$app/Contents/Helpers/wattlens"
for binary in "$app/Contents/MacOS/WattLens" "$ext/Contents/MacOS/WattLensWidget"; do
    actual="$(xcrun vtool -show-build "$binary" | awk '$1=="minos"{print $2}')"
    [[ "$actual" == "$wl_minimum" ]] || { echo "最低版本不匹配  $binary  $actual" >&2; exit 1; }
    echo "最低系统版本  ${binary:t}  macOS $actual"
done
codesign --force --sign "$signing" $signopts "$app"
codesign --verify --deep --strict --verbose=2 "$app"
python3 Tools/audit.py --app "$app"
if [[ "$signing" != "-" ]]; then
    codesign -dvv "$app" 2>&1 | awk -F= '/^TeamIdentifier=/ && length($2)==10 {found=1} END {exit !found}' || {
        echo "本机签名没有有效的开发团队标识，快捷指令可能无法注册。" >&2
        exit 1
    }
else
    echo "本机临时签名不含开发团队标识，系统快捷指令可能无法执行。参见 README.md。"
fi
WATTLENS_LANGUAGE=en "$app/Contents/Helpers/wattlens" --help > "$tmp/help-en.txt"
grep -Fq "Ports and power" "$tmp/help-en.txt"
WATTLENS_LANGUAGE=zh "$app/Contents/Helpers/wattlens" --help > "$tmp/help-zh.txt"
grep -Fq "接口和功率摘要" "$tmp/help-zh.txt"
echo "Bilingual CLI check passed"
ditto -c -k --keepParent --norsrc --noextattr "$app" "$out/WattLens-macOS.zip"
if [[ -e "$out/$product.app" ]]; then
    old="$out/WattLens-$(date +%Y%m%d-%H%M%S)-$$.app"
    mv "$out/$product.app" "$old"
    echo "上一版保存在 $old"
fi
mv "$app" "$out/$product.app"
echo "构建完成  $out/$product.app"
