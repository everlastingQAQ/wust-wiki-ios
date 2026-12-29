#!/usr/bin/env bash
set -euo pipefail
version=2.42.0
archive="$RUNNER_TEMP/xcodegen.zip"
curl --fail --silent --show-error --location --retry 3 \
  "https://github.com/yonaskolb/XcodeGen/releases/download/$version/xcodegen.zip" -o "$archive"
unzip -q "$archive" -d "$RUNNER_TEMP/generator"
generator=$(find "$RUNNER_TEMP/generator" -type f -name xcodegen -print -quit)
[[ -x "$generator" ]]
export PATH="$(dirname "$generator"):$PATH"
xcodegen --version
xcodegen generate --spec project.yml
xcodebuild -version
xcodebuild -showsdks
