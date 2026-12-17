#!/bin/bash
# Scans the tracked files, as they are in the working tree, for secrets with gitleaks. `make lint` calls it.
set -eu
PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

if ! command -v gitleaks >/dev/null; then
    echo "error: gitleaks not found; install it with 'brew install gitleaks'"
    exit 1
fi

cd "$(git rev-parse --show-toplevel)"
copy=$(mktemp -d)
trap 'rm -rf "$copy"' EXIT
# Deleted files are still in the index, so only those that exist are copied.
git ls-files -z | while IFS= read -r -d '' file; do
    if [ -e "$file" ]; then printf '%s\0' "$file"; fi
done | tar --null -T - -cf - | tar -xf - -C "$copy"
gitleaks dir "$copy" --no-banner --redact
