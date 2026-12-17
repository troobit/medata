#!/bin/bash
# Scans the tracked files for secrets with gitleaks (specs/platform/requirements.md 3.1).
# gitleaks reads a directory and would read build output and ignored data in the working tree,
# so the tracked files are copied to a temporary directory and that is scanned. Run by `make lint`.
set -euo pipefail

cd "$(dirname "$0")/../.."
if ! command -v gitleaks > /dev/null; then
    echo "error: gitleaks not installed (brew install gitleaks)"
    exit 1
fi

copy="$(mktemp -d)"
trap 'rm -rf "$copy"' EXIT

# Tracked files that are still on disk (a deleted one stays listed until the deletion is staged).
git ls-files -z | while IFS= read -r -d '' file; do
    if [[ -e "$file" ]]; then printf '%s\0' "$file"; fi
done | tar --null -T - -cf - | tar -xf - -C "$copy"

gitleaks dir "$copy" --no-banner --redact --verbose --log-level warn
