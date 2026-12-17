#!/bin/bash
# Tests for Config/scripts/stamp.sh, run by `make test`. The script reads the
# variables Xcode sets, so it is called directly against a temporary repository.
set -euo pipefail

SCRIPTS="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# Keep the user's git configuration (signing, hooks, default branch) out of the test.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

REPO="$WORK/repo"
git init -q "$REPO"
echo one > "$REPO/tracked.txt"
git -C "$REPO" add tracked.txt
git -C "$REPO" -c user.name=test -c user.email=test@example.invalid commit -q -m init
SHA="$(git -C "$REPO" rev-parse --short HEAD)"

failures=0
fail() { echo "FAIL: $1"; failures=$((failures + 1)); }

# Runs the script against REPO and prints the stamp it wrote.
stamp() {
    SRCROOT="$REPO" DERIVED_FILE_DIR="$WORK/derived" "$SCRIPTS/stamp.sh"
    sed -n 's/^#define MEDATA_BUILD_STAMP //p' "$WORK/derived/Stamp.h"
}

status() { git -C "$REPO" status --porcelain --ignored --untracked-files=all; }

check_status_unchanged() {
    local before after
    before="$(status)"
    stamp > /dev/null
    after="$(status)"
    [[ "$before" == "$after" ]] || fail "git status changed $1: '$before' became '$after'"
}

s="$(stamp)"
[[ "$s" =~ ^$SHA-[0-9]{8}-[0-9]{6}$ ]] || fail "clean tree gave '$s'"
check_status_unchanged "on a clean tree"

echo new > "$REPO/untracked.txt"
s="$(stamp)"
[[ "$s" =~ ^$SHA-[0-9]{8}-[0-9]{6}$ ]] || fail "an untracked file gave '$s'"

echo two >> "$REPO/tracked.txt"
s="$(stamp)"
[[ "$s" =~ ^$SHA-dirty-[0-9]{8}-[0-9]{6}$ ]] || fail "a changed tracked file gave '$s'"
check_status_unchanged "on a dirty tree"

if ((failures > 0)); then
    echo "stamp_test: $failures failed"
    exit 1
fi
echo "stamp_test: passed"
