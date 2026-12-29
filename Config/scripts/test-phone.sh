#!/bin/bash
# Tests the whole app on a phone in the trial copy, a second copy of Medata with identifiers of its
# own, for `make test-phone` (specs/training/design.md, Trial copy). CAPTURE is a capture bundle,
# ESTIMATES the number of estimates in a row, DEVICE the phone.
set -euo pipefail

cd "$(dirname "$0")/../.."
capture="${CAPTURE:?give a capture: make test-phone CAPTURE=<a .medatabundle of the corpus>}"
[[ -f "$capture" ]] || { echo "error: no capture at $capture" >&2; exit 1; }
estimates="${ESTIMATES:-3}"
device="${DEVICE:-you}"

app=rtob.MeData.Trial
derived=.build/DerivedData/Trial
results="$PWD/tmp/test-phone/$(date +%Y%m%d-%H%M%S)"
mkdir -p "$results"

build() {
    xcodebuild -quiet -project Medata.xcodeproj -scheme Medata -configuration Debug -derivedDataPath "$derived" \
        -destination "platform=iOS,name=$device" -allowProvisioningUpdates -collect-test-diagnostics never \
        MEDATA_BUNDLE_ID="$app" MEDATA_NAME="Medata Trial" -only-testing:MedataUITests/PhoneTests "$@"
}

build build-for-testing
# Fails where there is none.
xcrun devicectl device uninstall app --device "$device" "$app" > /dev/null 2>&1 || true
xcrun devicectl device install app --device "$device" "$derived/Build/Products/Debug-iphoneos/Medata.app"
xcrun devicectl device copy to --device "$device" --domain-type appDataContainer --domain-identifier "$app" \
    --source "$capture" --destination Documents/capture.medatabundle

# What was recorded is worth reading after a failed test too.
tested=0
TEST_RUNNER_MEDATA_PHONE_ESTIMATES="$estimates" build -resultBundlePath "$results/tests.xcresult" test-without-building || tested=$?

medata() { swift run --package-path Tools/medata medata "$@" --corpus "$results/corpus"; }
medata corpus init
medata pull --bundles --device "$device" --app "$app"
medata replay --out "$results/replay.json" > "$results/replay.txt"
Config/scripts/phone-estimates.sh "$results" "$estimates"
echo "$results"
exit "$tested"
