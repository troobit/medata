#!/bin/bash
# Tests the whole app on a phone in the trial copy, a second copy of Medata with identifiers of its
# own, for `make test-phone` (specs/training/design.md, Trial copy). CAPTURE is a capture bundle,
# ESTIMATES the number of estimates in a row, DEVICE the phone, CAMERA=off leaves the camera out.
set -euo pipefail

cd "$(dirname "$0")/../.."
capture="${CAPTURE:?give a capture: make test-phone CAPTURE=<a .medatabundle of the corpus>}"
[[ -f "$capture" ]] || { echo "error: no capture at $capture" >&2; exit 1; }
estimates="${ESTIMATES:-3}"
device="${DEVICE:-you}"
options=stored
[[ "${CAMERA:-on}" == on ]] || options=stored,no-camera

app=rtob.MeData.Trial
derived=.build/DerivedData/Trial
results="$PWD/tmp/test-phone/$(date +%Y%m%d-%H%M%S)"
mkdir -p "$results"

medata() { swift run --quiet --package-path Tools/medata medata "$@" --corpus "$results/corpus"; }
# launch <capture options> <devicectl options>...
launch() {
    xcrun devicectl device process launch --device "$device" --terminate-existing "${@:2}" --environment-variables \
        "{\"MEDATA_CAPTURE\":\"$1\",\"MEDATA_FAKE_SOURCES\":\"1\",\"MEDATA_NOTIFICATIONS\":\"denied\"}" \
        "$app" -- -developerMode YES -capturePath oneView
}

xcodebuild -quiet -project Medata.xcodeproj -scheme Medata -configuration Debug -derivedDataPath "$derived" \
    -destination "platform=iOS,name=$device" -allowProvisioningUpdates \
    MEDATA_BUNDLE_ID="$app" MEDATA_NAME="Medata Trial" build
# Over the one that is there, which keeps its access to the camera.
xcrun devicectl device install app --device "$device" "$derived/Build/Products/Debug-iphoneos/Medata.app"
xcrun devicectl device copy to --device "$device" --domain-type appDataContainer --domain-identifier "$app" \
    --source "$capture" --destination Documents/capture.medatabundle
medata corpus init
since="$(date +%s)000"

# The estimates in a row. What was recorded is read after a run that iOS ended too.
launch "$options,shoot=$estimates" --console 2>&1 | tee "$results/estimates.txt" || true
grep '^no shutter' "$results/estimates.txt" && exit 1

# One more, ended by its process id while the shape models run.
launch "$options,shoot=1" --console > "$results/interrupted.txt" 2>&1 &
for _ in $(seq 120); do grep -q '^Measuring' "$results/interrupted.txt" && break; sleep 1; done
pid="$(sed -n 's/^process \([0-9]*\).*/\1/p' "$results/interrupted.txt")"
xcrun devicectl device process signal --device "$device" --pid "$pid" --signal SIGKILL
wait || true
launch stored

# The launch makes the interrupted entry and publishes it.
for _ in $(seq 20); do
    sleep 3
    medata pull --bundles --device "$device" --app "$app" > "$results/pull.txt" || continue
    [[ -z "$(sqlite3 -readonly "$results/corpus/snapshot/medata.sqlite" \
        "SELECT 1 FROM estimation_log WHERE time >= $since AND entry ->> 'error' LIKE 'interrupted%' AND bundle = 'written'")" ]] || break
done
# So that the next run pulls its own alone.
medata pull --bundles --remove-pulled --device "$device" --app "$app" > "$results/pull.txt"
medata replay --out "$results/replay.json" > "$results/replay.txt"
echo "$results"
Config/scripts/phone-estimates.sh "$results" "$estimates" "$since"
