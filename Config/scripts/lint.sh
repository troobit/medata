#!/bin/sh
# Runs SwiftLint over the app, the widgets and the package sources. Errors fail the build.
# The app target's build phase and `make lint` both call this. Reads SRCROOT.
set -eu
PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

if ! command -v swiftlint >/dev/null; then
    echo "error: swiftlint not found; install it with 'brew install swiftlint'"
    exit 1
fi

cd "$SRCROOT"
set --
for folder in Medata MedataWidgets Packages/MedataKit/Sources; do
    if [ -d "$folder" ]; then
        set -- "$@" "$folder"
    fi
done
swiftlint lint --quiet --config .swiftlint.yml "$@"
