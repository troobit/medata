# Medata build commands (specs/platform/design.md, Build).
# Needs the newest released Xcode, SwiftLint and gitleaks (`brew install swiftlint gitleaks`).

SIMULATOR ?= iPhone 18 Pro
XCODEBUILD = xcodebuild -quiet -project Medata.xcodeproj -scheme Medata -derivedDataPath DerivedData
# MODEL_STUB replaces the bundled models with stubs. Only debug-stub and the app tests define it.
# Given on the command line, so the package's modules get it as well as the app.
STUB = 'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$$(inherited) MODEL_STUB'

.PHONY: debug debug-stub release test lint

debug:
	$(XCODEBUILD) -configuration Debug -destination 'generic/platform=iOS Simulator' build

debug-stub:
	$(XCODEBUILD) -configuration Debug -destination 'generic/platform=iOS Simulator' $(STUB) build

# Fails until training's bundling command has written Config/bundled.json.
release:
	$(XCODEBUILD) -configuration Release -destination 'generic/platform=iOS' build

test:
	Config/scripts/tests/run.sh
	swift test --package-path Packages/MedataKit
	$(XCODEBUILD) -destination 'platform=iOS Simulator,name=$(SIMULATOR)' $(STUB) test

# The secret scanner is gitleaks, run over the tracked files as they are in the working tree.
lint:
	SRCROOT='$(CURDIR)' Config/scripts/lint.sh
	Config/scripts/scan-secrets.sh
