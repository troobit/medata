#!/bin/bash
# Tests for `make test-phone` (specs/training/requirements.md 18.11, 18.12), run by `make test`.
# Nothing is built and no phone is used: stand-ins record the commands.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
CHECK="$ROOT/Config/scripts/phone-estimates.sh"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

failures=0
fail() { echo "FAIL: $1"; failures=$((failures + 1)); }

# The commands: every one that names an app names the trial copy.
mkdir -p "$work/bin" "$work/repo/Config/scripts"
cp "$ROOT/Config/scripts/test-phone.sh" "$work/repo/Config/scripts/"
printf '#!/bin/bash\necho "estimates $*" >> "%s/calls"\n' "$work" > "$work/repo/Config/scripts/phone-estimates.sh"
cat > "$work/bin/xcrun" <<'STAND_IN'
#!/bin/bash
echo "xcrun $*" >> "$WORK/calls"
case "$*" in
    *shoot=1\"*) echo "process 123"; echo Measuring;;
    *shoot=*) echo "${SAID:-estimate 97.8 g}"; exit "${ENDED:-0}";;
esac
STAND_IN
cat > "$work/bin/swift" <<'STAND_IN'
#!/bin/bash
echo "swift $*" >> "$WORK/calls"
[[ "$*" == *" pull "* ]] || exit 0
mkdir -p "${@: -1}/snapshot"
sqlite3 "${@: -1}/snapshot/medata.sqlite" "CREATE TABLE IF NOT EXISTS estimation_log (time INTEGER, bundle TEXT, entry TEXT);
    INSERT INTO estimation_log VALUES (9e15, 'written', '{\"error\":\"interrupted\"}')"
STAND_IN
printf '#!/bin/bash\necho "xcodebuild $*" >> "$WORK/calls"\n' > "$work/bin/xcodebuild"
printf '#!/bin/bash\n' > "$work/bin/sleep"
chmod +x "$work/bin/"* "$work/repo/Config/scripts/phone-estimates.sh"
touch "$work/a.medatabundle"
run() { env PATH="$work/bin:$PATH" WORK="$work" DEVICE='a phone' "$@" "$work/repo/Config/scripts/test-phone.sh" > "$work/out" 2>&1; }
called() { grep -qE -- "$1" "$work/calls" || fail "no call '$1' in: $(cat "$work/calls")"; }

run CAPTURE="$work/a.medatabundle" ESTIMATES=2 || fail "a whole run fails: $(cat "$work/out")"
! grep -E 'rtob\.MeData([^.]|\.[^T]|$)' "$work/calls" || fail "a command names Medata's own app"
# XCTest's UI tests raise a passcode prompt on the phone.
! grep -E '^xcodebuild.*test' <(sed 's/test-phone//g' "$work/calls") || fail "it runs XCTest on the phone"
called 'install app --device a phone'
called '"stored,shoot=2"'
called 'signal --device a phone --pid 123 --signal SIGKILL'
called 'pull .*--app rtob.MeData.Trial'
called '^estimates .* 2 [0-9]+$'
[[ "$(grep -c 'process launch' "$work/calls")" == 3 ]] || fail "the app is not launched again after its end"
rm "$work/calls"
run CAPTURE="$work/a.medatabundle" ENDED=1 CAMERA=off || true
called '"stored,no-camera,shoot=3"'
called '^estimates'
rm "$work/calls"
! run CAPTURE="$work/a.medatabundle" SAID='no shutter: camera access undetermined' || fail "it goes on where no photo can be taken"
rm "$work/calls"
! run CAPTURE= || fail "it runs with no capture"
[[ ! -e "$work/calls" ]] || fail "it does something with no capture"
[[ "$(make -n -C "$ROOT" test-phone CAPTURE=x DEVICE='a phone')" == *"DEVICE='a phone'"*test-phone.sh* ]] || fail "make does not name the phone"

# The check: two whole estimates and an interrupted one pass; each change fails.
results="$work/results"
database="$results/corpus/snapshot/medata.sqlite"
make_results() {
    rm -rf "$results"
    mkdir -p "$results/corpus/snapshot" "$results/corpus/captures"
    touch "$results/corpus/captures/C.medatabundle"
    local models='[{"role":"reconstruction","result":"answered","milliseconds":9000},{"role":"depth_completion","result":"answered","milliseconds":900}]'
    sqlite3 "$database" "CREATE TABLE estimation_log (attempt TEXT, time INTEGER, result TEXT, carbohydrate REAL, bundle TEXT, entry TEXT);
        INSERT INTO estimation_log VALUES ('old', 0, 'error', NULL, 'written', '{}'), ('A', 1, 'estimate', 50, 'written', '{\"leastMemoryBytes\":900000000,\"shapeModels\":$models}'),
            ('B', 2, 'estimate', 51, 'written', '{\"leastMemoryBytes\":800000000,\"shapeModels\":$models}'),
            ('C', 3, 'error', NULL, 'written', '{\"error\":\"interrupted.volume.prepare\"}')"
    echo '{"captures":[{"attempt":"A","recorded_carbohydrate":50,"difference":0},{"attempt":"B","recorded_carbohydrate":51,"difference":-0.004},{"attempt":"C","recorded_carbohydrate":null,"difference":null}]}' \
        > "$results/replay.json"
}
make_results
"$CHECK" "$results" 2 1 > "$work/out" 2>&1 || fail "whole results fail: $(cat "$work/out")"
refuses() { ! "$CHECK" "$results" 2 1 > /dev/null 2>&1 || fail "it passes with $1"; }
change() { make_results; sqlite3 "$database" "UPDATE estimation_log SET $2"; refuses "$1"; }
change "an estimate that did not complete" "result = 'error', carbohydrate = NULL WHERE attempt = 'A'"
change "a model that gave no answer" "entry = replace(entry, '\"answered\",\"milliseconds\":9000', '\"timeout\",\"milliseconds\":9000') WHERE attempt = 'A'"
change "a model that was not due" "entry = json_remove(entry, '\$.shapeModels[1]') WHERE attempt = 'A'"
change "a model with no time" "entry = json_remove(entry, '\$.shapeModels[0].milliseconds') WHERE attempt = 'A'"
change "no least memory" "entry = json_remove(entry, '\$.leastMemoryBytes') WHERE attempt = 'A'"
change "an estimate with no bundle" "bundle = 'failed' WHERE attempt = 'A'"
change "no interrupted entry" "entry = '{\"error\":\"out of memory\"}' WHERE attempt = 'C'"
make_results; rm "$results/corpus/captures/C.medatabundle"; refuses "no bundle of the interrupted estimate"
make_results; sed -i '' 's/-0.004/0.02/' "$results/replay.json"; refuses "a replay with another total"

if ((failures > 0)); then
    echo "test_phone_test: $failures failed"
    exit 1
fi
echo "test_phone_test: passed"
