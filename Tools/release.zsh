#!/bin/zsh
# No publish step. In --local-feed mode this script never calls notarytool.
set -euo pipefail
umask 077
cd "${0:A:h}/.."
kind="${1:-}"
dest="${2:?Use a new destination folder}"
dest="${dest:a}"
[[ ! -e "$dest" ]] || {echo "Choose an empty destination" >&2;exit 64;}
export WL_CHANNEL=community
: "${WL_ORIGIN:?HTTPS origin}" "${WL_UPDATE_PRIVATE_KEY:?EdDSA key path}" "${WL_SPARKLE:?Sparkle kit folder}"
[[ -f "$WL_UPDATE_PRIVATE_KEY" && -x "$WL_SPARKLE/bin/generate_appcast" ]] || exit 66
case "$kind" in
    --notarize)
        : "${WL_NOTARY_PROFILE:?Notarization Keychain profile}" "${WATTLENS_SIGN_IDENTITY:?Developer ID Application identity}"
        [[ "$WATTLENS_SIGN_IDENTITY" == "Developer ID Application:"* ]] || exit 64
        security find-identity -v -p codesigning | grep -Fq -- "$WATTLENS_SIGN_IDENTITY" || {
            echo "Developer ID Application is unavailable" >&2; exit 66
        }
        export WL_DISTRIBUTION=1
        good=true
        ;;
    --local-feed)
        [[ "$WL_ORIGIN" == https://*.invalid ]] || {echo "Use an .invalid hostname for rehearsal" >&2;exit 64;}
        export WATTLENS_SIGN_IDENTITY=- WL_DISTRIBUTION=0
        good=false
        ;;
    *) echo "Use --local-feed or --notarize" >&2;exit 64;;
esac
stage="$(mktemp -d -t wattlens-release)"
trap 'rm -rf "$stage"' EXIT
out="$stage/files"
mkdir -p "$out"
./build.command "$stage/build"
apps=("$stage/build"/*.app)
(( $#apps==1 )) || exit 64
app="$apps[1]"
version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
buildno="$(plutil -extract CFBundleVersion raw "$app/Contents/Info.plist")"
if [[ -n "${WL_PREVIOUS_BUILD:-}" ]];then
    [[ "$WL_PREVIOUS_BUILD" == <-> && "$buildno" -gt "$WL_PREVIOUS_BUILD" ]] || exit 65
fi
name="WattLens-$version-$buildno-$WL_CHANNEL"
if [[ "$good" == true ]];then
    codesign -dvvv "$app" 2>&1 | grep -Fq 'Authority=Developer ID Application:'
    xcrun notarytool submit "$stage/build/WattLens-macOS.zip" --keychain-profile "$WL_NOTARY_PROFILE" --wait
    xcrun stapler staple "$app"
    xcrun stapler validate "$app"
    spctl --assess --type execute --verbose=2 "$app"
fi
codesign --verify --deep --strict --verbose=2 "$app"
ditto -c -k --keepParent --norsrc --noextattr "$app" "$out/$name.zip"
"$WL_SPARKLE/bin/generate_appcast" --ed-key-file "$WL_UPDATE_PRIVATE_KEY" --maximum-deltas 0 \
    --download-url-prefix "$WL_ORIGIN/releases/$WL_CHANNEL/" "$out"
swift Tools/FeedCheck.swift "$out" "$app"
./Tools/Package.zsh "$out/$name.zip" "$out/$name.dmg"
if [[ "$good" == true ]];then
    codesign --sign "$WATTLENS_SIGN_IDENTITY" --timestamp "$out/$name.dmg"
    xcrun notarytool submit "$out/$name.dmg" --keychain-profile "$WL_NOTARY_PROFILE" --wait
    xcrun stapler staple "$out/$name.dmg"
    xcrun stapler validate "$out/$name.dmg"
    spctl --assess --type open --context context:primary-signature "$out/$name.dmg"
fi
hdiutil verify -quiet "$out/$name.dmg"
zsh Tools/manifest.zsh "$out" "$app" "$good"
ditto --norsrc --noextattr "$out" "$dest"
echo "Local files prepared at $dest"
