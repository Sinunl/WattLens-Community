#!/bin/zsh
# Called after the main executable has been built with compiler constants.
set -eu
source Tools/target.zsh
tmp="$1"
output="$2"
processor="$(xcrun --find appintentsmetadataprocessor)"
xcode="$(xcodebuild -version | awk '/Build version/{print $3}')"
print -l "$PWD"/Sources/*.swift >"$tmp/sources.txt"
print -r -- "$tmp/intents.swiftconstvalues" >"$tmp/constants.txt"
"$processor" --output "$output" --module-name WattLens --toolchain-dir "${processor:h:h:h}" \
  --sdk-root "$(xcrun --show-sdk-path)" --platform-family macOS --deployment-target "$wl_minimum" \
  --target-triple "$wl_target" --xcode-version "$xcode" --source-file-list "$tmp/sources.txt" \
  --swift-const-vals-list "$tmp/constants.txt" --deployment-aware-processing --force
meta="$output/Metadata.appintents/extract.actionsdata"
test -s "$meta"
for action in ReadPowerSummary ReadMacPower ReadBatteryPower ReadBatteryTemperature; do
    plutil -extract "actions.$action" json -o - "$meta" >/dev/null
done
echo "4 App Intent actions present"
