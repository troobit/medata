#!/bin/bash
# Tests for `make phone-runner` and the runner's entitlements (specs/training/requirements.md 18.2,
# 18.3), run by `make test`. Nothing is built: `make -n` prints what it would do.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
CONFIG="$ROOT/Config"
MEMORY=com.apple.developer.kernel.increased-memory-limit

failures=0
fail() { echo "FAIL: $1"; failures=$((failures + 1)); }

commands() { make -n -C "$ROOT" phone-runner "$@"; }
has() { [[ "$1" == *"$2"* ]] || fail "no '$2' in: $1"; }

# Whether an entitlements file has a key.
holds() { /usr/libexec/PlistBuddy -c "Print :$2" "$CONFIG/$1.entitlements" > /dev/null 2>&1; }

default="$(commands DEVICE='a phone')"
has "$default" "Tools/PhoneRunner/PhoneRunner.xcodeproj"
has "$default" "-configuration Release"
has "$default" "platform=iOS,name=a phone"
has "$default" "devicectl device install app --device 'a phone'"
has "$default" "PHONE_RUNNER_ENTITLEMENTS=PhoneRunner build"
[[ "$default" != *Medata.xcodeproj* && "$default" != *Medata.app* ]] || fail "it touches Medata: $default"
has "$(commands INCREASED_MEMORY=1)" "PHONE_RUNNER_ENTITLEMENTS=PhoneRunner-IncreasedMemory build"

# The runner has the memory limit Medata has.
medata=no; runner=no
holds Medata "$MEMORY" && medata=yes
holds PhoneRunner "$MEMORY" && runner=yes
[[ "$medata" == "$runner" ]] || fail "larger memory limit: Medata $medata, the runner $runner"
holds PhoneRunner-IncreasedMemory "$MEMORY" || fail "INCREASED_MEMORY=1 has no larger memory limit"

for file in PhoneRunner PhoneRunner-IncreasedMemory; do
    plutil -lint -s "$CONFIG/$file.entitlements" || fail "$file.entitlements cannot be read"
    for key in com.apple.security.application-groups keychain-access-groups; do
        ! holds "$file" "$key" || fail "$file.entitlements has $key"
    done
done

if ((failures > 0)); then
    echo "phone_runner_test: $failures failed"
    exit 1
fi
echo "phone_runner_test: passed"
