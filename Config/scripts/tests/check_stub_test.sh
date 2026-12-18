#!/bin/bash
# Tests for Config/scripts/check-stub.sh, run by `make test`. The script reads the
# variables Xcode sets, so it is called directly with them.
set -euo pipefail

SCRIPTS="$(cd "$(dirname "$0")/.." && pwd)"

failures=0
fail() { echo "FAIL: $1"; failures=$((failures + 1)); }

# Runs the check; prints its output and exit status as "<status> <output>".
check() {
    local out status=0
    out="$(CONFIGURATION="$1" SWIFT_ACTIVE_COMPILATION_CONDITIONS="$2" "$SCRIPTS/check-stub.sh" 2>&1)" || status=$?
    echo "$status $out"
}

r="$(check Release "MODEL_STUB")"
[[ "$r" == 0* ]] && fail "Release with MODEL_STUB passed"
[[ "$r" == *"error:"* ]] || fail "Release with MODEL_STUB printed no error: '$r'"

r="$(check Release "SOMETHING MODEL_STUB OTHER")"
[[ "$r" == 0* ]] && fail "Release with MODEL_STUB among other conditions passed"

r="$(check Release "")"
[[ "$r" == 0* ]] || fail "Release without MODEL_STUB failed: '$r'"

r="$(check Release "MODEL_STUBS")"
[[ "$r" == 0* ]] || fail "Release with a condition that only starts with MODEL_STUB failed: '$r'"

r="$(check Debug "DEBUG MODEL_STUB")"
[[ "$r" == 0* ]] || fail "Debug with MODEL_STUB failed: '$r'"

r="$(check Debug "DEBUG")"
[[ "$r" == 0* ]] || fail "Debug without MODEL_STUB failed: '$r'"

if ((failures > 0)); then
    echo "check_stub_test: $failures failed"
    exit 1
fi
echo "check_stub_test: passed"
