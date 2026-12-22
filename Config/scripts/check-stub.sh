#!/bin/bash
# Fails a Release build in which MODEL_STUB is defined (specs/platform/requirements.md 4.2).
# Only `make debug-stub` defines it. Inputs, as Xcode sets them: CONFIGURATION,
# SWIFT_ACTIVE_COMPILATION_CONDITIONS.
set -euo pipefail

[[ "$CONFIGURATION" == Release ]] || exit 0

if [[ " ${SWIFT_ACTIVE_COMPILATION_CONDITIONS:-} " == *" MODEL_STUB "* ]]; then
    echo "error: MODEL_STUB is defined in a Release build; only make debug-stub and make test define it"
    exit 1
fi
