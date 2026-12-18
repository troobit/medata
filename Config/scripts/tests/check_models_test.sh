#!/bin/bash
# Tests for Config/scripts/check-models.sh, run by `make test`. The script reads the
# variables Xcode sets, so it is called directly against a temporary source tree.
set -euo pipefail

SCRIPTS="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

failures=0
fail() { echo "FAIL: $1"; failures=$((failures + 1)); }

# A fresh source tree with the given bundled.json (none if empty) and models in Resources/.
tree() {
    local json="$1"; shift
    rm -rf "$WORK/src"
    mkdir -p "$WORK/src/Config" "$WORK/src/Medata/Resources"
    [[ -n "$json" ]] && echo "$json" > "$WORK/src/Config/bundled.json"
    for model in "$@"; do mkdir -p "$WORK/src/Medata/Resources/$model"; done
    return 0
}

# Runs the check on the tree; prints its exit status and output as "<status> <output>".
check() {
    local out status=0
    out="$(CONFIGURATION="$1" SRCROOT="$WORK/src" "$SCRIPTS/check-models.sh" 2>&1)" || status=$?
    echo "$status $out"
}

SEGMENTER='{"segmenter": {"version": "1", "weights_sha256": "3f9c2a71d0be", "strictest": []}}'

tree "$SEGMENTER"
r="$(check Release)"
[[ "$r" == 0* ]] && fail "Release with a listed model absent passed"
[[ "$r" == *"error: bundled model segmenter missing"* ]] || fail "Release with segmenter absent printed '$r'"

tree "$SEGMENTER" Segmenter.mlpackage
r="$(check Release)"
[[ "$r" == 0* ]] || fail "Release with the listed model present failed: '$r'"
[[ "$r" == *Reconstruction* || "$r" == *DepthCompletion* ]] && fail "a model bundled.json does not list was looked for: '$r'"

tree '{"segmenter": {}, "reconstruction": {}, "depth-completion": {}}' Segmenter.mlpackage Reconstruction.mlpackage
r="$(check Release)"
[[ "$r" == *"error: bundled model depth-completion missing"* ]] || fail "Release with depth-completion absent printed '$r'"

tree ""
r="$(check Release)"
[[ "$r" == 0* ]] && fail "Release with no bundled.json passed"
[[ "$r" == *"error:"*"Config/bundled.json"* ]] || fail "Release with no bundled.json did not name it: '$r'"

tree "$SEGMENTER"
r="$(check Debug)"
[[ "$r" == 0* ]] || fail "Debug with a listed model absent failed: '$r'"

tree ""
r="$(check Debug)"
[[ "$r" == 0* ]] || fail "Debug with no bundled.json failed: '$r'"

if ((failures > 0)); then
    echo "check_models_test: $failures failed"
    exit 1
fi
echo "check_models_test: passed"
