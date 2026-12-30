#!/usr/bin/env bash
set -euo pipefail
device=$(Scripts/select-simulator.py)
echo "Simulator $device"
xcrun simctl bootstatus "$device" -b
xcodebuild test -project WUSTWiki.xcodeproj -scheme WUSTWiki -configuration Debug \
  -destination "platform=iOS Simulator,id=$device" -derivedDataPath build/simulator \
  -parallel-testing-enabled NO -resultBundlePath Tests.xcresult \
  WIKI_COMMIT="$(git rev-parse --short=7 HEAD)"
