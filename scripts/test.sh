#!/bin/sh
# No installation, administrative access, application launch or power changes.
set -eu
cd "$(dirname "$0")/.."
for script in scripts/*.sh; do /bin/sh -n "$script"; done
python3 scripts/check-project.py
python3 scripts/test-power-helper.py

data="$PWD/build/V11Tests"
build_vibemode() {
    xcodebuild -project VibeMode.xcodeproj -scheme VibeMode \
        -destination 'platform=macOS,arch=arm64' -derivedDataPath "$data" \
        -parallel-testing-enabled NO -quiet "$@"
}
mkdir -p "$data"
xcrun swiftc -swift-version 6 VibeMode/NetworkReadiness.swift scripts/test-network-readiness.swift -o "$data/network-check"
"$data/network-check"
results=$(mktemp -d "$data/results.XXXXXXXX")
build_vibemode test -resultBundlePath "$results/test.xcresult"
xcrun xcresulttool get test-results summary --path "$results/test.xcresult" > "$results/summary.json"
python3 - "$results/summary.json" <<'PYTHON'
import json, sys
with open(sys.argv[1]) as file:
    report = json.load(file)
count = report["totalTestCount"]
if not count or report["passedTests"] != count:
    sys.exit("Missing, skipped or failing tests")
print(f"{count} XCTest cases passed")
PYTHON
build_vibemode -configuration Release build
app="$data/Build/Products/Release/VibeMode.app"
test "$(lipo -archs "$app/Contents/MacOS/VibeMode")" = arm64
test "$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")" = 1.1
cmp scripts/install-passwordless-pmset.sh "$app/Contents/Resources/install-passwordless-pmset.sh"
codesign --verify --strict "$app"
echo "VibeMode 1.1 tests and Release checks passed."
