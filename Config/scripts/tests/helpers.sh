# shellcheck shell=sh
# Sourced by the tests. Build scripts read the variables Xcode sets, so tests set them and call the scripts.
# shellcheck disable=SC2034  # used by the tests that source this file
scripts=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

fail() {
    echo "  $1"
    failures=$((failures + 1))
}

# expect_status <want> <label> <command...>: runs the command, keeps its output in $output.
expect_status() {
    want=$1 label=$2
    shift 2
    status=0
    output=$("$@" 2>&1) || status=$?
    if [ "$want" = nonzero ]; then
        [ "$status" -ne 0 ] || fail "$label: exit 0, wanted non-zero"
    else
        [ "$status" -eq "$want" ] || fail "$label: exit $status, wanted $want: $output"
    fi
}

expect_output() {
    echo "$output" | grep -Eq -- "$2" || fail "$1: output lacks '$2': $output"
}

finish() {
    [ "$failures" -eq 0 ]
}
