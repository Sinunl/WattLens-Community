#!/bin/zsh
# Sourced in build.command, after the executable targets are selected.
channel="community"
[[ "${WL_CHANNEL:-community}" == "$channel" ]] || { echo "Only the community channel is supported." >&2; exit 64; }
product="WattLens Community"
origin="${WL_ORIGIN:-}"
bundle="${WL_BUNDLE_ID:-local.wattlens.batterymonitor}.community"
if [[ -n "$origin" ]]; then
    [[ -n "${WL_SPARKLE:-}" ]] || { echo "WL_ORIGIN requires a configured updater" >&2; exit 64; }
    print -r -- "$origin" | grep -Eq '^https://[A-Za-z0-9.-]+(:[0-9]{1,5})?$' || exit 64
fi
signopts=(--timestamp=none)
if [[ "${WL_DISTRIBUTION:-0}" == 1 ]]; then
    [[ "$signing" == "Developer ID Application:"* && "$origin" == https://* && -n "${WL_SPARKLE:-}" ]] || {
        echo "A Developer ID, HTTPS site and signed update feed are required." >&2; exit 64
    }
    signopts=(--timestamp --options runtime)
fi
app="$tmp/$product.app"
mainplist="$app/Contents/Info.plist"
ext="$app/Contents/PlugIns/WattLensWidget.appex"
extplist="$ext/Contents/Info.plist"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$ext/Contents/MacOS"
cp -X Resources/Info.plist "$mainplist"
cp -X Widget/Info.plist "$extplist"
plutil -replace CFBundleDisplayName -string "$product" "$mainplist"
plutil -replace CFBundleName -string "$product" "$mainplist"
plutil -replace CFBundleDisplayName -string "$product" "$extplist"
plutil -replace CFBundleIdentifier -string "$bundle" "$mainplist"
plutil -replace CFBundleIdentifier -string "$bundle.widget" "$extplist"
plutil -replace WLChannel -string "$channel" "$mainplist"
plutil -replace WLOrigin -string "$origin" "$mainplist"
updateflags=()
if [[ -n "${WL_SPARKLE:-}" ]]; then
    [[ "$origin" == https://* && -n "${WL_UPDATE_PUBLIC_KEY:-}" ]] || exit 64
    [[ "$(print -rn -- "$WL_UPDATE_PUBLIC_KEY" | base64 -D | wc -c | tr -d ' ')" == 32 ]] || exit 64
    kit="$WL_SPARKLE"
    sourceFrameworks="$kit/Sparkle.xcframework/macos-arm64_x86_64"
    libs="$app/Contents/Frameworks"
    framework="$libs/Sparkle.framework"
    [[ "$(plutil -extract CFBundleShortVersionString raw "$sourceFrameworks/Sparkle.framework/Resources/Info.plist")" == 2.11.0 ]] || exit 65
    mkdir -p "$libs"
    ditto --norsrc --noextattr "$sourceFrameworks/Sparkle.framework" "$framework"
    cmp "$kit/LICENSE" LICENSES/Sparkle-2.11.0.txt
    ver="$framework/Versions/B"
    for nested in "$ver"/XPCServices/*.xpc "$ver/Autoupdate" "$ver/Updater.app"; do
        codesign --force --sign "$signing" $signopts --preserve-metadata=entitlements "$nested"
    done
    codesign --force --sign "$signing" $signopts "$framework"
    updateflags=(-D WL_UPDATES -F "$sourceFrameworks" -framework Sparkle -Xlinker -rpath -Xlinker '@executable_path/../Frameworks')
    plutil -insert SUFeedURL -string "$origin/releases/$channel/appcast.xml" "$mainplist"
    plutil -insert SUPublicEDKey -string "$WL_UPDATE_PUBLIC_KEY" "$mainplist"
    plutil -insert SUVerifyUpdateBeforeExtraction -bool YES "$mainplist"
    plutil -insert SURequireSignedFeed -bool YES "$mainplist"
    plutil -insert SURequireFeedBundleIdentifier -bool YES "$mainplist"
    plutil -insert SUEnableAutomaticChecks -bool NO "$mainplist"
    plutil -insert SUSendProfileInfo -bool NO "$mainplist"
fi
