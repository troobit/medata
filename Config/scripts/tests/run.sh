#!/bin/sh
# Runs every test-*.sh beside this file. `make test` calls it.
set -u
cd "$(dirname "$0")" || exit 1
failed=0
for t in test-*.sh; do
    if sh "$t"; then echo "ok   $t"; else echo "FAIL $t"; failed=1; fi
done
exit "$failed"
