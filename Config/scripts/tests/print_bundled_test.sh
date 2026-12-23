#!/bin/bash
# Tests for Config/print-bundled.sh, run by `make test`. The script reads the variables Xcode
# sets, so it is called directly against a temporary source tree.
set -euo pipefail

CONFIG="$(cd "$(dirname "$0")/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

failures=0
fail() { echo "FAIL: $1"; failures=$((failures + 1)); }

# Runs the script on the tree; prints its exit status and output as "<status> <output>".
printed() {
    local out status=0
    out="$(SRCROOT="$WORK" "$CONFIG/print-bundled.sh" 2>&1)" || status=$?
    echo "$status $out"
}
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }

RESOURCES="$WORK/Medata/Resources"
mkdir -p "$WORK/Config" "$RESOURCES"
weights() { echo "$RESOURCES/$1.mlpackage/Data/com.apple.CoreML/weights/weight.bin"; }
for model in Segmenter Reconstruction DepthCompletion; do
    mkdir -p "$(dirname "$(weights $model)")"
    echo "$model" > "$(weights $model)"
done
echo '{}' > "$RESOURCES/FoodDatabase.json"

r="$(printed)"
[[ "$r" == "0 " ]] || fail "with no bundled.json printed '$r'"

echo '{}' > "$WORK/Config/bundled.json"
r="$(printed)"
[[ "$r" == "0 " ]] || fail "with nothing bundled printed '$r'"

cat > "$WORK/Config/bundled.json" <<JSON
{
  "segmenter": {"version": "3f9c2a71d0be", "weights_sha256": "$(sha "$(weights Segmenter)")", "strictest": ["CC BY 4.0"]},
  "reconstruction": {"version": "0a1b2c3d4e5f", "weights_sha256": "$(sha "$(weights Reconstruction)")", "strictest": []},
  "depth-completion": {"version": "9e8d7c6b5a40", "weights_sha256": "$(sha "$(weights DepthCompletion)")", "strictest": []},
  "food-database": {"edition": "032c0e126131", "sha256": "$(sha "$RESOURCES/FoodDatabase.json")", "strictest": []}
}
JSON
ENTRIES="bundled segmenter 3f9c2a71d0be
bundled reconstruction 0a1b2c3d4e5f
bundled depth-completion 9e8d7c6b5a40
bundled food-database 032c0e126131"
r="$(printed)"
[[ "$r" == "0 $ENTRIES" ]] || fail "matching files printed '$r'"

# A file that is not the one bundled.json describes is named, and the build goes on.
echo changed > "$(weights Reconstruction)"
echo changed > "$RESOURCES/FoodDatabase.json"
r="$(printed)"
[[ "$r" == 0* ]] || fail "a changed file failed the build: '$r'"
[[ "$(grep -c '^warning: ' <<< "$r")" == 2 ]] || fail "two changed files gave '$r'"
[[ "$r" == *"warning: Reconstruction.mlpackage"* && "$r" == *"warning: FoodDatabase.json"* ]] \
    || fail "changed files were not named: '$r'"
[[ "$(grep '^bundled \|^0 bundled ' <<< "$r")" == "0 $ENTRIES" ]] || fail "changed files left out an entry: '$r'"

# So is one that is not there.
rm -r "$RESOURCES/Segmenter.mlpackage"
r="$(printed)"
[[ "$r" == 0*"warning: Segmenter.mlpackage"* ]] || fail "an absent file printed '$r'"

echo 'not json' > "$WORK/Config/bundled.json"
r="$(printed)"
[[ "$r" == 0* ]] && fail "an unreadable bundled.json passed: '$r'"

if ((failures > 0)); then
    echo "print_bundled_test: $failures failed"
    exit 1
fi
echo "print_bundled_test: passed"
