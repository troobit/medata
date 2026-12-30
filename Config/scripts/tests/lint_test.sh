#!/bin/bash
# Lints the fixtures in lint-fixtures/ with the project's .swiftlint.yml, run by `make test`.
# The fixtures mirror the linted folders, so rules scoped by path treat them as they treat the
# real code. A failing fixture marks each line its rule must flag with `// expect`; a clean
# fixture must pass every rule.
set -euo pipefail

TESTS="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$TESTS/../../.." && pwd)"
FIXTURES="$TESTS/lint-fixtures"

failures=0
fail() { echo "FAIL: $1"; failures=$((failures + 1)); }

# Prints "<line> <rule>" for each violation in a fixture, sorted by line. SwiftLint exits 2
# when it finds errors; any other failure stops the test.
violations() {
    local out status=0
    out="$(cd "$FIXTURES" && swiftlint lint --quiet --no-cache --config "$ROOT/.swiftlint.yml" --reporter json "$1")" || status=$?
    if ((status != 0 && status != 2)); then
        echo "lint_test: swiftlint exited $status on $1" >&2
        exit 1
    fi
    echo "$out" | jq -r '.[] | "\(.line) \(.rule_id)"' | sort -n
}

# A fixture fails on its own rule exactly on the lines marked `expect`.
fails_on() {
    local rule="$1" fixture="$2" found expected lines rules
    found="$(violations "$fixture")"
    expected="$(grep -n '// expect$' "$FIXTURES/$fixture" | cut -d: -f1)"
    lines="$(echo "$found" | cut -d' ' -s -f1 | uniq)"
    rules="$(echo "$found" | cut -d' ' -s -f2 | sort -u)"
    [[ "$lines" == "$expected" ]] || fail "$fixture: flagged lines '${lines//$'\n'/ }', expected '${expected//$'\n'/ }'"
    [[ "$rules" == "$rule" ]] || fail "$fixture: rules '${rules//$'\n'/ }', expected '$rule'"
}

passes() {
    local found
    found="$(violations "$1")"
    [[ -z "$found" ]] || fail "$1: expected no violations, got '${found//$'\n'/ }'"
}

fails_on colour_outside_tokens Medata/Pages/Fixture/ColourView.swift
fails_on network_outside_clients Packages/MedataKit/Sources/Platform/NetworkUse.swift
fails_on network_outside_clients Packages/MedataKit/Sources/Glucose/Source.swift
fails_on device_identity Medata/App/DeviceIdentity.swift
fails_on location_outside_place_search Packages/MedataKit/Sources/RemoteEstimation/Lookup/Location.swift
fails_on deprecated_scenekit Medata/Pages/Fixture/SceneKitUse.swift
passes Medata/Pages/Fixture/CleanView.swift
passes Packages/MedataKit/Sources/Tokens/Colours.swift
passes Packages/MedataKit/Sources/LibreLinkUp/Client.swift
passes Packages/MedataKit/Sources/RemoteEstimation/Client.swift
passes Packages/MedataKit/Sources/RemoteEstimation/PlaceSearch/Finder.swift

if ((failures > 0)); then
    echo "lint_test: $failures failed"
    exit 1
fi
echo "lint_test: passed"
