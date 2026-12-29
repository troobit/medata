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
chmod +x "$work/repo/Config/scripts/phone-estimates.sh"
for tool in xcodebuild xcrun swift; do
    printf '#!/bin/bash\necho "%s $*" >> "%s/calls"\ncase "$*" in *test-without-building) exit "${TESTS_EXIT:-0}";; esac\n' "$tool" "$work" > "$work/bin/$tool"
    chmod +x "$work/bin/$tool"
done
touch "$work/a.medatabundle"
run() { PATH="$work/bin:$PATH" DEVICE='a phone' "$@" "$work/repo/Config/scripts/test-phone.sh" > "$work/out" 2>&1; }

run env CAPTURE="$work/a.medatabundle" ESTIMATES=2 || fail "a whole run fails: $(cat "$work/out")"
! grep -E 'rtob\.MeData([^.]|\.[^T]|$)' "$work/calls" || fail "a command names Medata's own app"
[[ "$(grep -c 'rtob.MeData.Trial' "$work/calls")" == 5 ]] || fail "the trial copy is not named by each command: $(cat "$work/calls")"
grep -q 'estimates .* 2$' "$work/calls" || fail "the entries are not checked"
rm "$work/calls"
! TESTS_EXIT=65 run env CAPTURE="$work/a.medatabundle" || fail "a failed test passes"
grep -q '^estimates' "$work/calls" || fail "a failed test leaves the entries unread"
rm "$work/calls"
! run env CAPTURE= || fail "it runs with no capture"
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
        INSERT INTO estimation_log VALUES ('A', 1, 'estimate', 50, 'written', '{\"leastMemoryBytes\":900000000,\"shapeModels\":$models}'),
            ('B', 2, 'estimate', 51, 'written', '{\"leastMemoryBytes\":800000000,\"shapeModels\":$models}'),
            ('C', 3, 'error', NULL, 'written', '{\"error\":\"interrupted.volume.prepare\"}')"
    echo '{"captures":[{"recorded_carbohydrate":50,"difference":0},{"recorded_carbohydrate":51,"difference":-0.004},{"recorded_carbohydrate":null,"difference":null}]}' \
        > "$results/replay.json"
}
make_results
"$CHECK" "$results" 2 > "$work/out" 2>&1 || fail "whole results fail: $(cat "$work/out")"
refuses() { ! "$CHECK" "$results" 2 > /dev/null 2>&1 || fail "it passes with $1"; }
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
