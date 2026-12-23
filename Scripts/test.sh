#!/bin/zsh
# Headless unit tests (no windows, no ExifTool).
#   Scripts/test.sh                 unit tests
#   Scripts/test.sh --integration   also the end-to-end tests that run the bundled ExifTool on temp files
set -euo pipefail
cd "$(dirname "$0")/.."
xcodegen generate >/dev/null
if [[ "${1:-}" == "--integration" ]]; then export TEST_RUNNER_METADATAKIT_INTEGRATION=1; fi
xcodebuild test -project MetadataKit.xcodeproj -scheme MetadataKitTests -derivedDataPath build/DD \
  CODE_SIGNING_ALLOWED=NO 2>&1 | grep -E "✘|Test run with|error:|recorded an issue|skipped" || true
