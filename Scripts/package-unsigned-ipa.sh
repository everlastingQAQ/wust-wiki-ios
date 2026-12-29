#!/usr/bin/env bash
set -euo pipefail
app=${1:?Expected path to WUSTWiki.app}
out=${2:-out}
[[ $(basename "$app") == WUSTWiki.app ]]
[[ -f "$app/Info.plist" && -f "$app/PrivacyInfo.xcprivacy" && ! -e "$app/PlugIns" ]]
[[ $(/usr/libexec/PlistBuddy -c 'Print :CFBundleSupportedPlatforms:0' "$app/Info.plist") == iPhoneOS ]]
bin="$app/WUSTWiki"
# lipo treats every argument after -verify_arch as an architecture.
xcrun lipo "$bin" -verify_arch arm64
plutil -lint "$app/PrivacyInfo.xcprivacy"
mkdir -p "$out"
out=$(cd "$out" && pwd)
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/Payload"
ditto "$app" "$stage/Payload/WUSTWiki.app"
cd "$stage"
ipa=WUSTWiki-unsigned.ipa
COPYFILE_DISABLE=1 zip -qry "$ipa" Payload
unzip -t "$ipa"
shasum -a 256 "$ipa" > "$ipa.sha256"
shasum -a 256 -c "$ipa.sha256"
mv "$ipa" "$ipa.sha256" "$out/"
