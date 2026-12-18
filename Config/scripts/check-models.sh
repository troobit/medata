#!/bin/bash
# Fails a Release build when a model that Config/bundled.json lists is absent from
# Medata/Resources/ (specs/platform/requirements.md 4.3). Training's bundle.py writes
# bundled.json; without it a Release build fails. Kinds that are not models are not checked.
# Inputs, as Xcode sets them: CONFIGURATION, SRCROOT.
set -euo pipefail

[[ "$CONFIGURATION" == Release ]] || exit 0

bundled="$SRCROOT/Config/bundled.json"
if [[ ! -f "$bundled" ]]; then
    echo "error: Config/bundled.json missing; training's bundle.py writes it"
    exit 1
fi

# Model kind in bundled.json, and the file bundle.py copies it to.
models=(
    "segmenter Segmenter.mlpackage"
    "reconstruction Reconstruction.mlpackage"
    "depth-completion DepthCompletion.mlpackage"
)

missing=0
for entry in "${models[@]}"; do
    read -r kind file <<< "$entry"
    listed="$(jq --arg kind "$kind" 'has($kind)' "$bundled")"   # an unreadable file stops the build here
    [[ "$listed" == true ]] || continue
    if [[ ! -e "$SRCROOT/Medata/Resources/$file" ]]; then
        echo "error: bundled model $kind missing"
        missing=1
    fi
done
exit "$missing"
