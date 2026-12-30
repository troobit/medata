#!/bin/bash
# Tests for `make test-siri` (specs/voice/requirements.md 7.1), run by `make test`. Nothing is built.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
said="$(make -n -C "$ROOT" test-siri DEVICE='a phone')"
failures=0
names() { [[ "$said" == *"$1"* ]] || { echo "FAIL: no '$1' in: $said"; failures=$((failures + 1)); }; }

names '-only-testing:MedataUITests/SiriScript'
names 'name=a phone'
names '-test-iterations 3'
# Its records are not the user's.
names 'MEDATA_BUNDLE_ID=rtob.MeData.Trial'
[[ "$(make -n -C "$ROOT" test-ui)" == *'-skip-testing:MedataUITests/SiriScript'* ]] ||
    { echo "FAIL: make test-ui runs the script"; failures=$((failures + 1)); }

((failures == 0)) || { echo "test_siri_test: $failures failed"; exit 1; }
echo "test_siri_test: passed"
