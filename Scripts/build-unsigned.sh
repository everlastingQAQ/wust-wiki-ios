#!/usr/bin/env bash
set -euo pipefail
xcodebuild build -project WUSTWiki.xcodeproj -scheme WUSTWiki \
  -configuration Preview -sdk iphoneos -destination 'generic/platform=iOS' \
  -derivedDataPath build/device CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
  WIKI_COMMIT="$(git rev-parse --short=7 HEAD)"
Scripts/package-unsigned-ipa.sh build/device/Build/Products/Preview-iphoneos/WUSTWiki.app out
