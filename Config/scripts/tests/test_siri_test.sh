#!/bin/bash
# Tests for `make test-siri` (specs/voice/requirements.md 7.1), run by `make test`. Nothing is built and no
# phone is used: `make -n` prints the commands.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
failures=0
fail() { echo "FAIL: $1"; failures=$((failures + 1)); }

said="$(make -n -C "$ROOT" test-siri DEVICE='a phone')"
has() { grep -qF -- "$1" <<< "$said" || fail "make test-siri does not say '$1': $said"; }

has "-only-testing:MedataUITests/SiriScript"
has "platform=iOS,name=a phone"
has "-test-iterations 3"
# The trial copy, so the script writes no record of the user's, and the suite is told which app that is.
has "MEDATA_BUNDLE_ID=rtob.MeData.Trial"
has "TEST_RUNNER_MEDATA_BUNDLE_ID=rtob.MeData.Trial"
has "MEDATA_NAME='Medata Trial'"

# The simulator's UI tests leave the script out.
ui="$(make -n -C "$ROOT" test-ui)"
grep -qF -- "-skip-testing:MedataUITests/SiriScript" <<< "$ui" || fail "make test-ui does not skip the script: $ui"

[[ $failures -eq 0 ]] || exit 1
echo "test_siri_test: passed"
