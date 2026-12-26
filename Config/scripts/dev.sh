#!/bin/bash
# Builds a tag and installs it on a phone, for `make dev` (specs/platform/design.md, Build).
# The tag is checked out in its own worktree, .build/dev/src, so the checkout this runs from is
# not touched and the build stamp is the tag's commit, never -dirty. Any name git resolves to a
# commit is accepted. The build is Debug, signed for the device; it is installed, not launched,
# so a locked phone does not fail it.
# Usage: dev.sh <tag> <device>, the device by the name `xcrun devicectl list devices` shows.
set -euo pipefail

usage="usage: make dev TAG=<tag> [DEVICE=<phone name>]"
tag="${1:?$usage}"
device="${2:?$usage}"

root="$(cd "$(dirname "$0")/../.." && pwd)"
src="$root/.build/dev/src"
derived="$root/.build/dev/DerivedData"

commit="$(git -C "$root" rev-parse --verify --quiet "$tag^{commit}")" || {
    echo "error: no tag or commit '$tag'"
    exit 1
}

# A worktree whose folder was deleted with .build stays registered until pruned.
git -C "$root" worktree prune
if [[ -e "$src/.git" ]]; then
    git -C "$src" checkout --quiet --detach "$commit"
else
    git -C "$root" worktree add --quiet --detach "$src" "$commit"
fi

"$root/Config/scripts/models.sh" "$src"

xcodebuild -quiet -project "$src/Medata.xcodeproj" -scheme Medata -configuration Debug \
    -destination "platform=iOS,name=$device" -derivedDataPath "$derived" \
    -allowProvisioningUpdates build

xcrun devicectl device install app --device "$device" \
    "$derived/Build/Products/Debug-iphoneos/Medata.app"

echo "Installed $tag ($(git -C "$src" rev-parse --short HEAD)) on $device"
