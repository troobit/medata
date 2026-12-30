# Build commands (specs/platform/design.md, Build). Every one works on the code that is checked out.
#
#   make models      put the models Config/bundled.json records in Medata/Resources/, from $MEDATA_DATA or data/
#   make debug       Debug build for the simulator
#   make debug-stub  the same with stub models (MODEL_STUB)
#   make release     Release build for a phone; fails without Config/bundled.json, which training writes
#   make dev         Debug build, installed on the phone DEVICE names (see `xcrun devicectl list devices`)
#   make phone-runner  the app that runs one model for `medata phone-run`, installed on the phone DEVICE names;
#                    INCREASED_MEMORY=1 gives it the larger memory limit iOS offers
#   make test-phone  the whole app on the phone DEVICE names, in a second copy of it beside Medata: ESTIMATES
#                    estimates (3) of the capture bundle CAPTURE, and one the app's end cuts short; CAMERA=off leaves the camera out
#   make test        everything but the UI tests: build scripts, packages, Python tools, the app's unit tests
#   make test-ui     the app's UI tests, on WORKERS copies of the simulator at once
#   make test-siri   the script of spoken requests, said to Siri three times on the phone DEVICE names, against
#                    the trial copy of the app (docs/VOICE.md)
#   make lint        SwiftLint (.swiftlint.yml), ruff over Tools/, a secret scan of the tracked files
#
# SIMULATOR names the simulator the app's tests use, on the newest iOS runtime that has it. The tests
# build the app with stub models, which the capture tests need.

SIMULATOR ?= iPhone 18 Pro
WORKERS   ?= 4
DEVICE    ?= you
ESTIMATES ?= 3
CAMERA    ?= on

DERIVED    := .build/DerivedData
TRIAL_APP  := rtob.MeData.Trial
XCODEBUILD := xcodebuild -quiet -project Medata.xcodeproj -scheme Medata -derivedDataPath $(DERIVED)
DEBUG      := $(XCODEBUILD) -configuration Debug
STUB       := 'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$$(inherited) MODEL_STUB'
TEST_APP   := $(DEBUG) $(STUB) -destination 'platform=iOS Simulator,name=$(SIMULATOR),OS=latest' test

# A UI test can stop for good at XCTest's idle wait, so each gets 180 seconds and one more try
# (docs/agent-notes/platform-build.md, Test limits).
UI_LIMITS := -test-timeouts-enabled YES -default-test-execution-time-allowance 180 \
	-retry-tests-on-failure -test-iterations 2

.PHONY: models debug debug-stub release dev phone-runner test-phone test test-ui test-siri lint

models:
	Config/scripts/models.sh

debug: models
	$(DEBUG) -destination 'generic/platform=iOS Simulator' build

debug-stub:
	$(DEBUG) $(STUB) -destination 'generic/platform=iOS Simulator' build

release: models
	$(XCODEBUILD) -configuration Release -destination 'generic/platform=iOS' -allowProvisioningUpdates build

dev: models
	$(DEBUG) -destination 'platform=iOS,name=$(DEVICE)' -allowProvisioningUpdates build
	xcrun devicectl device install app --device '$(DEVICE)' $(DERIVED)/Build/Products/Debug-iphoneos/Medata.app

phone-runner:
	xcodebuild -quiet -project Tools/PhoneRunner/PhoneRunner.xcodeproj -scheme PhoneRunner -derivedDataPath $(DERIVED)/PhoneRunner \
		-configuration Release -destination 'platform=iOS,name=$(DEVICE)' -allowProvisioningUpdates \
		PHONE_RUNNER_ENTITLEMENTS=PhoneRunner$(if $(filter 1,$(INCREASED_MEMORY)),-IncreasedMemory) build
	xcrun devicectl device install app --device '$(DEVICE)' $(DERIVED)/PhoneRunner/Build/Products/Release-iphoneos/PhoneRunner.app

test-phone: models
	DEVICE='$(DEVICE)' CAPTURE='$(CAPTURE)' ESTIMATES='$(ESTIMATES)' CAMERA='$(CAMERA)' Config/scripts/test-phone.sh

test:
	@for t in Config/scripts/tests/*_test.sh; do "$$t" || exit 1; done
	swift test --package-path Packages/MedataKit
	swift test --package-path Tools/medata
	uv run --project Tools pytest Tools
	$(TEST_APP) -only-testing:MedataTests

test-ui:
	$(TEST_APP) -only-testing:MedataUITests -skip-testing:MedataUITests/SiriScript $(UI_LIMITS) \
		-parallel-testing-enabled YES -parallel-testing-worker-count $(WORKERS)

# The trial copy has identifiers of its own, so the script's records are not the user's. The suite is told
# which app to speak to through the test runner's environment.
test-siri: models
	TEST_RUNNER_MEDATA_BUNDLE_ID=$(TRIAL_APP) xcodebuild -quiet -project Medata.xcodeproj -scheme Medata -configuration Debug \
		-derivedDataPath $(DERIVED)/Trial -destination 'platform=iOS,name=$(DEVICE)' -allowProvisioningUpdates \
		MEDATA_BUNDLE_ID=$(TRIAL_APP) MEDATA_NAME='Medata Trial' \
		test -only-testing:MedataUITests/SiriScript -test-iterations 3

lint:
	Config/scripts/lint.sh
	uv run --project Tools ruff check Tools
	Config/scripts/secret-scan.sh
