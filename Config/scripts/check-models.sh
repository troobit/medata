#!/bin/sh
# Fails a Release build when a model that Config/bundled.json lists is absent from Resources (platform 4.3).
# The training spec's bundling command writes bundled.json; without the file a Release build fails.
# Reads CONFIGURATION and SRCROOT.
set -eu

[ "$CONFIGURATION" = Release ] || exit 0

list="$SRCROOT/Config/bundled.json"
if [ ! -f "$list" ]; then
    echo "error: Config/bundled.json missing"
    exit 1
fi

failed=0
check() {
    # A kind the file does not list is not looked for.
    plutil -extract "$1" json -o /dev/null "$list" 2>/dev/null || return 0
    if [ ! -e "$SRCROOT/Medata/Resources/$2" ]; then
        echo "error: bundled model $1 missing"
        failed=1
    fi
}
check segmenter Segmenter.mlpackage
check reconstruction Reconstruction.mlpackage
check depth-completion DepthCompletion.mlpackage
exit "$failed"
