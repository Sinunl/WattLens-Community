#!/bin/zsh
set -euo pipefail
# Optional. The local build has no framework dependency.
dest="${1:?Choose a new directory for Sparkle}"
[[ ! -e "$dest" ]] || {echo 'Destination already exists' >&2; exit 64;}
dir="$(mktemp -d -t wattlens-sparkle)"
trap 'rm -rf "$dir"' EXIT
archive="$dir/Sparkle.zip"
curl --fail --location --silent --show-error --proto '=https' --proto-redir '=https' \
  --retry 2 --max-time 180 https://github.com/sparkle-project/Sparkle/releases/download/2.11.0/Sparkle-for-Swift-Package-Manager.zip -o "$archive"
echo "f5328479d1cc4474e22ee872b4bba05f1db736490aedf9edfa50cf07f98a6c15  $archive" | shasum -a 256 -c -
ditto -x -k "$archive" "$dest"
test -x "$dest/bin/generate_appcast"
test -x "$dest/bin/sign_update"
test -f "$dest/LICENSE"
