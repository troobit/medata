#!/bin/sh
# Each fixture fails on its own rule under the project's SwiftLint configuration; the clean one passes.
# Fixtures sit at paths that mirror the linted folders, because the rules exempt modules by path.
# shellcheck source=helpers.sh
. "$(dirname "$0")/helpers.sh"
PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

root=$(cd "$scripts/../.." && pwd)
fixtures="$scripts/tests/lint-fixtures"

lint() {
    swiftlint lint --quiet --config "$root/.swiftlint.yml" "$fixtures/$1"
}

# expect_only <rule> <fixture>: the fixture fails, on that rule and no other.
expect_only() {
    expect_status nonzero "$2" lint "$2"
    expect_output "$2" "error: .*\\($1\\)"
    echo "$output" | grep -v "($1)" | grep -q "error:" && fail "$2: fails on another rule: $output"
}

expect_only colour_outside_tokens Medata/Pages/Settings/ColourLiteral.swift
expect_only network_outside_network_modules Packages/MedataKit/Sources/Records/UsesURLSession.swift
expect_only device_identity Medata/App/VendorIdentifier.swift
expect_status 0 "clean fixture" lint Medata/Pages/Settings/Clean.swift
expect_status 0 "colour inside Tokens" lint Packages/MedataKit/Sources/Tokens/ColourInTokens.swift
expect_status 0 "URLSession inside RemoteEstimation" lint Packages/MedataKit/Sources/RemoteEstimation/UsesURLSession.swift

finish
