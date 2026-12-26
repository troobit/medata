#!/bin/bash
# Puts the models Config/bundled.json records in Medata/Resources/, for `make models` and the builds
# (specs/training/design.md, Bundling). They come from MEDATA_DATA, by default the data folder of
# the main checkout, so a worktree finds them too.
set -euo pipefail

cd "$(dirname "$0")/../.."
main="$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")"
export MEDATA_DATA="${MEDATA_DATA:-$main/data}"
uv run --quiet --project Tools Tools/bundle.py models
