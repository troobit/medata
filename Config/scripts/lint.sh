#!/bin/bash
# Runs SwiftLint with .swiftlint.yml over the folders it names: Medata/, MedataWidgets/,
# Packages/MedataKit/Sources/, Tools/medata/Sources/ and Tools/PhoneRunner/ (specs/platform/design.md, Build: Lint).
# Run by the app's Lint build phase and by `make lint`. Errors fail the build.
set -euo pipefail

cd "$(dirname "$0")/../.."
PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"   # Xcode's script environment leaves out Homebrew

if ! command -v swiftlint > /dev/null; then
    echo "error: SwiftLint not installed (brew install swiftlint)"
    exit 1
fi
swiftlint lint --quiet
