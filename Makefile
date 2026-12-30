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
#   make test-siri   the voice script said to Siri three times over, on the phone DEVICE names, in the same second copy
#   make test        everything but the UI tests: build scripts, packages, Python tools, the app's unit tests
#   make test-ui     the app's UI tests, on WORKERS copies of the simulator at once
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
XCODEBUILD := xcodebuild -quiet -project Medata.xcodeproj -scheme Medata -derivedDataPath $(DERIVED)
DEBUG      := $(XCODEBUILD) -configuration Debug
STUB       := 'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$$(inherited) MODEL_STUB'
TEST_APP   := $(DEBUG) $(STUB) -destination 'platform=iOS Simulator,name=$(SIMULATOR),OS=latest' test

# A UI test can stop for good at XCTest's idle wait, so each gets 180 seconds and one more try
# (docs/agent-notes/platform-build.md, Test limits).
UI_LIMITS := -test-timeouts-enabled YES -default-test-execution-time-allowance 180 \
	-retry-tests-on-failure -test-iterations 2
SIRI_SCRIPT := MedataUITests/SiriScript

.PHONY: models debug debug-stub release dev phone-runner test-phone test-siri test test-ui lint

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

test-siri: models
	xcodebuild -quiet -project Medata.xcodeproj -scheme Medata -derivedDataPath $(DERIVED)/Trial -configuration Debug \
		-destination 'platform=iOS,name=$(DEVICE)' -allowProvisioningUpdates \
		MEDATA_BUNDLE_ID=rtob.MeData.Trial MEDATA_NAME='Medata Trial' \
		-only-testing:$(SIRI_SCRIPT) -test-iterations 3 test

test:
	@for t in Config/scripts/tests/*_test.sh; do "$$t" || exit 1; done
	swift test --package-path Packages/MedataKit
	swift test --package-path Tools/medata
	uv run --project Tools pytest Tools
	$(TEST_APP) -only-testing:MedataTests

test-ui:
	$(TEST_APP) -only-testing:MedataUITests -skip-testing:$(SIRI_SCRIPT) $(UI_LIMITS) \
		-parallel-testing-enabled YES -parallel-testing-worker-count $(WORKERS)

lint:
	Config/scripts/lint.sh
	uv run --project Tools ruff check Tools
	Config/scripts/secret-scan.sh
