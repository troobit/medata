#!/bin/sh
# Release fails with MODEL_STUB defined or a listed model absent; Debug passes both (platform 4.2, 4.3).
# shellcheck source=helpers.sh
. "$(dirname "$0")/helpers.sh"

root="$work/root"
mkdir -p "$root/Config" "$root/Medata/Resources/Segmenter.mlpackage"

stub() {
    CONFIGURATION=$1 SWIFT_ACTIVE_COMPILATION_CONDITIONS=$2 sh "$scripts/check-stub.sh"
}
models() {
    CONFIGURATION=$1 SRCROOT="$root" sh "$scripts/check-models.sh"
}

expect_status nonzero "Release with MODEL_STUB" stub Release "OTHER MODEL_STUB"
expect_output "Release with MODEL_STUB" "^error: .*MODEL_STUB"
expect_status 0 "Release without MODEL_STUB" stub Release "OTHER"
expect_status 0 "Debug with MODEL_STUB" stub Debug "DEBUG MODEL_STUB"
expect_status 0 "Debug without MODEL_STUB" stub Debug "DEBUG"

expect_status nonzero "Release without bundled.json" models Release
expect_output "Release without bundled.json" "^error: .*Config/bundled.json"
expect_status 0 "Debug without bundled.json" models Debug

# Reconstruction is listed and absent; depth-completion is absent and not listed.
cat > "$root/Config/bundled.json" <<'JSON'
{
  "segmenter": { "version": "a", "weights_sha256": "b", "strictest": [] },
  "reconstruction": { "version": "c", "weights_sha256": "d", "strictest": [] },
  "food-database": { "edition": "e", "sha256": "f", "strictest": [] }
}
JSON
expect_status nonzero "Release with a listed model absent" models Release
expect_output "Release with a listed model absent" "^error: bundled model reconstruction missing\$"
echo "$output" | grep -q "depth-completion" && fail "an unlisted model was looked for"
echo "$output" | grep -q "segmenter" && fail "a present model was reported"
expect_status 0 "Debug with a listed model absent" models Debug

mkdir "$root/Medata/Resources/Reconstruction.mlpackage"
expect_status 0 "Release with every listed model present" models Release

finish
