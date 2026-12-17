#!/bin/bash
# Writes the build stamp <git short sha>[-dirty]-<YYYYMMDD-HHMMSS> to $DERIVED_FILE_DIR/Stamp.h.
# Info.plist preprocessing takes that header as its prefix and fills MedataBuildStamp with it
# (specs/platform/requirements.md 5.1). -dirty means a tracked file differs from HEAD;
# untracked files do not count. Nothing in the source tree is written.
# Inputs, as Xcode sets them: SRCROOT, DERIVED_FILE_DIR.
set -euo pipefail

sha="$(git -C "$SRCROOT" rev-parse --short HEAD)"
dirty=""
git -C "$SRCROOT" diff --quiet HEAD || dirty="-dirty"

mkdir -p "$DERIVED_FILE_DIR"
echo "#define MEDATA_BUILD_STAMP $sha$dirty-$(date +%Y%m%d-%H%M%S)" > "$DERIVED_FILE_DIR/Stamp.h"
