#!/bin/bash
# Puts the models Config/bundled.json records in Medata/Resources/, for `make models` and the builds
# (specs/training/design.md, Bundling). They come from MEDATA_DATA, by default the data folder of
# the main checkout, so a worktree finds them too.
# Usage: models.sh [<checkout>], by default the one this script is in.
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
main="$(dirname "$(git -C "$root" rev-parse --path-format=absolute --git-common-dir)")"
export MEDATA_DATA="${MEDATA_DATA:-$main/data}"
uv run --quiet --project "$root/Tools" "$root/Tools/bundle.py" models --repository "${1:-$root}"
