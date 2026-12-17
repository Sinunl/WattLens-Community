#!/bin/zsh
# Called after verifying the feed, app, ZIP and DMG in release.zsh.
set -euo pipefail
umask 077
files="$1"
app="$2"
flag="$3"
plist="$app/Contents/Info.plist"
[[ -f "$plist" && ( "$flag" == true || "$flag" == false ) ]] || exit 64
if [[ "$flag" == true ]]; then
    xcrun stapler validate "$app"
    images=("$files"/*.dmg)
    (( $#images==1 )) || exit 65
    xcrun stapler validate "$images[1]"
fi
pathToTool="${WL_SPARKLE:?}/bin/sign_update"
plutil -convert json -o "$files/metadata.tmp" "$plist"
node --input-type=module - "$files" "$flag" <<'NODE'
import {readdirSync,writeFileSync,readFileSync,unlinkSync} from 'node:fs'
import {join} from 'node:path'
import {createHash} from 'node:crypto'
const [dir,flag]=process.argv.slice(2)
const path=join(dir,'metadata.tmp')
const p=JSON.parse(readFileSync(path,'utf8'))
unlinkSync(path)
const {WLOrigin:origin,WLChannel:channel,CFBundleShortVersionString:version,CFBundleVersion:build,
  CFBundleIdentifier:bundle,SUPublicEDKey}=p
if(origin!==process.env.WL_ORIGIN||channel!==process.env.WL_CHANNEL||
   SUPublicEDKey!==process.env.WL_UPDATE_PUBLIC_KEY || channel!=='community')throw Error('Application configuration mismatch')
const hash=data=>createHash('sha256').update(data).digest('hex')

const items=readdirSync(dir).filter(n=>/\.(dmg|zip|xml)$/.test(n)).sort().map(name=>({
  name,sha256:hash(readFileSync(join(dir,name)))
}))
if(items.length!==3)throw new Error("Incomplete release")
writeFileSync(join(dir,'release.json'),JSON.stringify({origin,channel,version,build,bundle,notarized:flag==='true',items},null,2))
NODE
"$pathToTool" --ed-key-file "${WL_UPDATE_PRIVATE_KEY:?}" -p "$files/release.json" > "$files/release.sig"
"$pathToTool" --ed-key-file "$WL_UPDATE_PRIVATE_KEY" --verify "$files/release.json" "$(cat "$files/release.sig")"
