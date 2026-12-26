#!/bin/bash
# Tests for Config/scripts/dev.sh, run by `make test`. The script is copied into a temporary
# repository and run with stand-ins for xcodebuild and xcrun that record their arguments,
# so nothing is built and no phone is needed.
set -euo pipefail

SCRIPTS="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

# Keep the user's git configuration (signing, hooks, default branch) out of the test.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

REPO="$WORK/repo"
git init -q "$REPO"
commit() {
    echo "$1" > "$REPO/tracked.txt"
    git -C "$REPO" add tracked.txt
    git -C "$REPO" -c user.name=test -c user.email=test@example.invalid commit -q -m "$1"
}
commit one
git -C "$REPO" tag first
commit two
git -C "$REPO" tag second
mkdir -p "$REPO/Config/scripts"
cp "$SCRIPTS/dev.sh" "$REPO/Config/scripts/"

printf '#!/bin/bash\necho "models $*" >> "%s/calls"\n' "$WORK" > "$REPO/Config/scripts/models.sh"
chmod +x "$REPO/Config/scripts/models.sh"

mkdir "$WORK/bin"
for tool in xcodebuild xcrun; do
    printf '#!/bin/bash\necho "%s $*" >> "%s/calls"\n' "$tool" "$WORK" > "$WORK/bin/$tool"
    chmod +x "$WORK/bin/$tool"
done

failures=0
fail() { echo "FAIL: $1"; failures=$((failures + 1)); }

dev() { PATH="$WORK/bin:$PATH" "$REPO/Config/scripts/dev.sh" "$@"; }
built() { cat "$REPO/.build/dev/src/tracked.txt"; }

dev first "my phone" > /dev/null
[[ "$(built)" == one ]] || fail "first tag built '$(built)'"
grep -q "^xcodebuild .*-destination platform=iOS,name=my phone .*build$" "$WORK/calls" \
    || fail "build did not name the device"
grep -q "^xcrun devicectl device install app --device my phone .*/Debug-iphoneos/Medata.app$" "$WORK/calls" \
    || fail "install did not name the device and the app"

[[ "$(head -1 "$WORK/calls")" == "models "*/.build/dev/src ]] || fail "the tag's models were not put in place before the build"

# A second tag reuses the worktree, and the checkout the script runs from stays where it was.
dev second "my phone" > /dev/null
[[ "$(built)" == two ]] || fail "second tag built '$(built)'"
dev first "my phone" > /dev/null
[[ "$(built)" == one ]] || fail "going back to the first tag built '$(built)'"
[[ "$(cat "$REPO/tracked.txt")" == two ]] || fail "the main checkout was changed"

# The worktree is made again after .build is deleted.
rm -rf "$REPO/.build"
dev second "my phone" > /dev/null
[[ "$(built)" == two ]] || fail "after deleting .build, built '$(built)'"

: > "$WORK/calls"
if out="$(dev missing "my phone" 2>&1)"; then fail "an unknown tag succeeded"; fi
[[ "$out" == "error: no tag or commit 'missing'" ]] || fail "unknown tag said '$out'"
if dev "" "my phone" > /dev/null 2>&1; then fail "an empty tag succeeded"; fi
[[ ! -s "$WORK/calls" ]] || fail "a failed run still built or installed"

if ((failures > 0)); then
    echo "dev_test: $failures failed"
    exit 1
fi
echo "dev_test: passed"
