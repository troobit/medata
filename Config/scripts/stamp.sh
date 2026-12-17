#!/bin/sh
# Writes the build stamp <short sha>[-dirty]-<YYYYMMDD-HHMMSS> to Stamp.h (platform 5.1).
# The header is the Info.plist's preprocessing prefix, so no tracked file changes.
# Reads SRCROOT and DERIVED_FILE_DIR.
set -eu

sha=$(git -C "$SRCROOT" rev-parse --short HEAD)
dirty=
if [ -n "$(git -C "$SRCROOT" status --porcelain --untracked-files=no)" ]; then
    dirty=-dirty
fi
stamp="$sha$dirty-$(date +%Y%m%d-%H%M%S)"

mkdir -p "$DERIVED_FILE_DIR"
printf '#define MEDATA_BUILD_STAMP %s\n' "$stamp" > "$DERIVED_FILE_DIR/Stamp.h"
echo "stamp $stamp"
