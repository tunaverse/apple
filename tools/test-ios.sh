#!/bin/bash
# usage: tools/test-ios.sh [OLDER]
# Runs the iOS app's tests in a simulator of their own, then installs the app over an older build and looks for what that
# one had. JOBS limits what is compiled at once. OLDER is the folder an earlier run built in, build/test; without it the older build is this one, called older.
set -euo pipefail
cd "$(dirname "$0")/.."
xcodebuild=(xcodebuild -project Tuna.xcodeproj -scheme "Tuna iOS" ${JOBS:+-jobs "$JOBS"})
device=$(xcrun simctl create "Tuna tests" "${DEVICE:-iPhone 17}")
trap 'xcrun simctl shutdown "$device" 2> /dev/null || true; xcrun simctl delete "$device"' EXIT
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" > /dev/null

build() { "${xcodebuild[@]}" -quiet build-for-testing -destination "id=$device" -derivedDataPath "$1" "${@:2}"; }
run() {
  local results=build/test-results/$((SECONDS))
  "${xcodebuild[@]}" -quiet -parallel-testing-enabled NO test-without-building -destination "id=$device" -derivedDataPath "$1" \
    -resultBundlePath $results "${@:2}" > /dev/null && { xcrun xcresulttool get test-results summary --path $results | grep -E '"(passed|failed|skipped)Tests"'; return; }
  xcrun xcresulttool get test-results summary --path $results >&2
  return 1
}

rm -rf build/test-results; mkdir -p build/test-results
build build/test
export TEST_RUNNER_PLUGINS_COMMIT=$(. engine/pins.sh; echo "$PLUGINS_COMMIT")
run build/test -skip-testing:TunaIOSUITests/UpdateTests -skip-testing:TunaIOSUITests/ClipboardTests

xcrun simctl ui "$device" appearance dark
TEST_RUNNER_APPEARANCE=dark run build/test -only-testing:TunaIOSUITests/PageEdgesTests/testThePageReachesEveryEdge
xcrun simctl ui "$device" appearance light

run build/test -only-testing:TunaIOSUITests/ClipboardTests
copied=$(xcrun simctl pbpaste "$device")
[ "$copied" = "from elsewhere and back" ] || { echo "the clipboard holds: $copied" >&2; exit 1; }

older=${1:-build/test-older}
[ -n "${1:-}" ] || build "$older" CURRENT_PROJECT_VERSION=0
xcrun simctl uninstall "$device" org.tungo.tuna-app
run "$older" -only-testing:TunaIOSUITests/UpdateTests/testOlderBuild
run build/test -only-testing:TunaIOSUITests/UpdateTests/testNewerBuild
