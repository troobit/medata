#!/bin/sh
# Fails a Release build in which MODEL_STUB is defined (platform 4.2).
# Reads CONFIGURATION and SWIFT_ACTIVE_COMPILATION_CONDITIONS.
set -eu

[ "$CONFIGURATION" = Release ] || exit 0
case " ${SWIFT_ACTIVE_COMPILATION_CONDITIONS:-} " in
    *" MODEL_STUB "*)
        echo "error: MODEL_STUB is defined in a Release build"
        exit 1
        ;;
esac
