#!/bin/zsh
set -eu
dest="$1"
source Tools/target.zsh
identity="$wl_target $(swiftc --version 2>/dev/null | head -1) $(xcrun --show-sdk-path)"
mkdir -p "$dest/PortData.bundle/Contents/Resources"
rebuild=0
if [[ ! -f "$dest/.wl-target" || "$(cat "$dest/.wl-target")" != "$identity" ]]; then
    rebuild=1
fi
rsync -a --delete --delete-excluded --exclude='.*' --include='/community-vendors.tsv' --include='/*.lproj/' --include='/*.lproj/Localizable.strings' --include='/*.lproj/Localizable.stringsdict' --exclude='*' Vendor/WhatCableCore/Resources/ "$dest/PortData.bundle/Contents/Resources/"
cat > "$dest/PortData.bundle/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>local.wattlens.ports</string><key>CFBundlePackageType</key><string>BNDL</string><key>CFBundleDevelopmentRegion</key><string>en</string></dict></plist>
PLIST
for module in WhatCableCore WhatCableDarwinBackend; do
    manifest=$(find "Vendor/$module" -name '*.swift' -print0 | xargs -0 shasum -a 256 | LC_ALL=C sort | shasum -a 256)
    if [[ "$rebuild" == 1 || "$manifest" != "$(cat "$dest/.$module-manifest" 2>/dev/null || true)" || ! -e "$dest/$module.swiftmodule" || ! -e "$dest/$module.o" ]] || [[ -n "$(find "Vendor/$module" -name '*.swift' -newer "$dest/$module.o" -print -quit)" ]]; then
        echo "Building $module"
        swiftc -swift-version 5 -target "$wl_target" -parse-as-library -I "$dest" -whole-module-optimization -Osize -emit-module -emit-module-path "$dest/$module.swiftmodule" -emit-object -module-name "$module" Vendor/$module/**/*.swift -o "$dest/$module.o"
        print -r -- "$manifest" > "$dest/.$module-manifest"
        rebuild=1
    fi
done
if [[ "$rebuild" == 1 || ! -e "$dest/NVMe.o" || Sources/Live.h -nt "$dest/NVMe.o" || Sources/NVMe.h -nt "$dest/NVMe.o" || Sources/NVMe.c -nt "$dest/NVMe.o" ]]; then
    xcrun --sdk macosx clang -target "$wl_target" -O2 -Werror=unguarded-availability -c Sources/NVMe.c -o "$dest/NVMe.o"
fi
if [[ "$rebuild" == 1 || ! -e "$dest/Live.o" || Sources/Live.h -nt "$dest/Live.o" || Sources/Live.c -nt "$dest/Live.o" ]]; then
    xcrun --sdk macosx clang -target "$wl_target" -O2 -Wall -Werror=unguarded-availability -c Sources/Live.c -o "$dest/Live.o"
fi
print -r -- "$identity" > "$dest/.wl-target"
