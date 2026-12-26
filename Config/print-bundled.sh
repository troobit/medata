#!/bin/bash
# Prints what the build bundles, one line for each entry of Config/bundled.json, which training's
# bundle.py writes (specs/training/requirements.md 4.7), and warns of a file in Medata/Resources/
# that is not the one its entry describes. The estimate order is printed whole: each path's entries
# in order, a blend with its weights and an entry with its measured bound (16.11). With no
# bundled.json there is nothing to print.
# Inputs, as Xcode sets them: SRCROOT.
set -euo pipefail

bundled="$SRCROOT/Config/bundled.json"
[[ -f "$bundled" ]] || exit 0

# Kind, version or edition, and checksum. An unreadable file stops the build here.
entries="$(jq -r 'to_entries[] | [.key, .value.version // .value.edition, .value.weights_sha256 // .value.sha256] | @tsv' "$bundled")"
[[ -n "$entries" ]] || exit 0

# A model's checksum is that of its weight file.
weights="Data/com.apple.CoreML/weights/weight.bin"
while IFS=$'\t' read -r kind version checksum; do
    echo "bundled $kind $version"
    case "$kind" in
        segmenter) file="Segmenter.mlpackage/$weights" ;;
        reconstruction) file="Reconstruction.mlpackage/$weights" ;;
        depth-completion) file="DepthCompletion.mlpackage/$weights" ;;
        food-database) file="FoodDatabase.json" ;;
        order) file="estimate-order.json" ;;
        *) continue ;;
    esac
    path="$SRCROOT/Medata/Resources/$file"
    if [[ ! -f "$path" || "$(shasum -a 256 "$path" | cut -d' ' -f1)" != "$checksum" ]]; then
        warning="${file%%/*} in Medata/Resources is not the $kind Config/bundled.json describes"
        [[ "$file" == *.mlpackage/* ]] && warning+="; run make models"
        echo "warning: $warning"
    fi
    if [[ "$kind" == order && -f "$path" ]]; then
        jq -r '.paths | to_entries[] | . as $path | "bundled order \(.key): " + ([.value.entries[]
            | (.method // .blend // "remote:\(.remote):\(.way)") as $entry
            | $entry
              + (if .weights then " [" + ([.weights | to_entries[] | "\(.key) \(.value)"] | join(", ")) + "]" else "" end)
              + (($path.value.bounds // {})[$entry] | if . then " bound \(.)" else "" end)
            ] | join(", "))' "$path"
    fi
done <<< "$entries"
