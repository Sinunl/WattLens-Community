#!/bin/zsh
set -euo pipefail
stage="$(mktemp -d -t wattlens-package)"
cleanWattLensStage() { rm -rf "$stage"; }
trap cleanWattLensStage EXIT
ditto -x -k "$1" "$stage"
apps=("$stage"/*.app)
(( $#apps==1 )) || exit 64
codesign --verify --strict --deep --verbose=2 "$apps[1]"
ln -s /Applications "$stage/Applications"
hdiutil create -quiet -volname "${apps[1]:t:r}" -srcfolder "$stage" -fs HFS+ -format UDZO "$2"
hdiutil verify "$2" | tail -3
