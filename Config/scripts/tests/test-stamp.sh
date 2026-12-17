#!/bin/sh
# The stamp is <short sha>[-dirty]-<YYYYMMDD-HHMMSS> (platform 5.1) and writing it changes no tracked file.
# shellcheck source=helpers.sh
. "$(dirname "$0")/helpers.sh"

repo="$work/repo"
git init -q "$repo"
echo one > "$repo/tracked.txt"
git -C "$repo" add tracked.txt
git -C "$repo" -c user.name=test -c user.email=test@example.com commit -q -m first
sha=$(git -C "$repo" rev-parse --short HEAD)

stamp() {
    SRCROOT="$repo" DERIVED_FILE_DIR="$work/derived" sh "$scripts/stamp.sh" >/dev/null
    cat "$work/derived/Stamp.h"
}

expect_status 0 "clean tree" stamp
expect_output "clean tree" "^#define MEDATA_BUILD_STAMP $sha-[0-9]{8}-[0-9]{6}\$"
[ -z "$(git -C "$repo" status --porcelain)" ] || fail "clean tree: git status changed"

echo untracked > "$repo/untracked.txt"
before=$(git -C "$repo" status --porcelain)
expect_status 0 "untracked file" stamp
expect_output "untracked file" "^#define MEDATA_BUILD_STAMP $sha-[0-9]{8}-[0-9]{6}\$"
[ "$before" = "$(git -C "$repo" status --porcelain)" ] || fail "untracked file: git status changed"

echo two > "$repo/tracked.txt"
before=$(git -C "$repo" status --porcelain)
expect_status 0 "changed tracked file" stamp
expect_output "changed tracked file" "^#define MEDATA_BUILD_STAMP $sha-dirty-[0-9]{8}-[0-9]{6}\$"
[ "$before" = "$(git -C "$repo" status --porcelain)" ] || fail "changed tracked file: git status changed"

finish
