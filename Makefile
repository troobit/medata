# Build commands (specs/platform/design.md, Build).
#
#   make models      put the models Config/bundled.json records in Medata/Resources/, from $MEDATA_DATA or data/;
#                    make debug, make release and make dev do it themselves
#   make debug       Debug build for the simulator
#   make debug-stub  Debug build for the simulator with stub models (MODEL_STUB)
#   make release     Release build for a device; fails without Config/bundled.json, which training writes
#   make test        build-script and lint tests, package tests and the Python tools' tests on the Mac, then the
#                    app's tests on a simulator (each limited to 180 seconds and retried once); the app is built
#                    with stub models (MODEL_STUB), as its capture tests need (specs/estimation/design.md,
#                    Testing Strategy)
#   make lint        SwiftLint (.swiftlint.yml), ruff over Tools/, then a secret scan of the tracked files
#   make dev         Debug build of a tag, installed on a phone: make dev TAG=records-merged
#                    (TAG and DEVICE may also be set in the environment)
#
# Secret scanner: gitleaks (brew install gitleaks), run by Config/scripts/secret-scan.sh.
# SIMULATOR names the simulator `make test` runs on; the newest iOS runtime with that name is used.
# DEVICE names the phone `make dev` installs on, as `xcrun devicectl list devices` shows it.

PROJECT    := Medata.xcodeproj
SCHEME     := Medata
DERIVED    := .build/DerivedData
SIMULATOR  ?= iPhone 18 Pro
DEVICE     ?= you
XCODEBUILD := xcodebuild -quiet -project $(PROJECT) -scheme $(SCHEME) -derivedDataPath $(DERIVED)

# Each app test gets 180 seconds, and a test that fails is run once more. Without the limit a UI test
# that stops at XCTest's idle wait holds the run until it is killed; what this costs is in
# docs/agent-notes/platform-build.md (Test limits).
TEST_LIMITS := -test-timeouts-enabled YES -default-test-execution-time-allowance 180 \
	-retry-tests-on-failure -test-iterations 2

.PHONY: models debug debug-stub release test lint dev

models:
	Config/scripts/models.sh

debug: models
	$(XCODEBUILD) -configuration Debug -destination 'generic/platform=iOS Simulator' build

debug-stub:
	$(XCODEBUILD) -configuration Debug -destination 'generic/platform=iOS Simulator' build \
		'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$$(inherited) MODEL_STUB'

release: models
	$(XCODEBUILD) -configuration Release -destination 'generic/platform=iOS' -allowProvisioningUpdates build

test:
	@for t in Config/scripts/tests/*_test.sh; do "$$t" || exit 1; done
	swift test --package-path Packages/MedataKit
	swift test --package-path Tools/medata
	uv run --project Tools pytest Tools
	$(XCODEBUILD) -configuration Debug -destination 'platform=iOS Simulator,name=$(SIMULATOR),OS=latest' $(TEST_LIMITS) test \
		'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$$(inherited) MODEL_STUB'

lint:
	Config/scripts/lint.sh
	uv run --project Tools ruff check Tools
	Config/scripts/secret-scan.sh

dev:
	Config/scripts/dev.sh '$(TAG)' '$(DEVICE)'
