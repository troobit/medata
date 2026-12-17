# Build commands (specs/platform/design.md, Build).
#
#   make debug       Debug build for the simulator
#   make debug-stub  Debug build for the simulator with stub models (MODEL_STUB); nothing else defines it
#   make release     Release build for a device; fails without Config/bundled.json, which training writes
#   make test        build-script and lint tests and package tests on the Mac, then the app's tests on a simulator
#   make lint        SwiftLint (.swiftlint.yml), then a secret scan of the tracked files
#
# Secret scanner: gitleaks (brew install gitleaks), run by Config/scripts/secret-scan.sh.
# SIMULATOR names the simulator `make test` runs on; the newest iOS runtime with that name is used.

PROJECT    := Medata.xcodeproj
SCHEME     := Medata
DERIVED    := .build/DerivedData
SIMULATOR  ?= iPhone 18 Pro
XCODEBUILD := xcodebuild -quiet -project $(PROJECT) -scheme $(SCHEME) -derivedDataPath $(DERIVED)

.PHONY: debug debug-stub release test lint

debug:
	$(XCODEBUILD) -configuration Debug -destination 'generic/platform=iOS Simulator' build

debug-stub:
	$(XCODEBUILD) -configuration Debug -destination 'generic/platform=iOS Simulator' build \
		'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$$(inherited) MODEL_STUB'

release:
	$(XCODEBUILD) -configuration Release -destination 'generic/platform=iOS' -allowProvisioningUpdates build

test:
	@for t in Config/scripts/tests/*_test.sh; do "$$t" || exit 1; done
	swift test --package-path Packages/MedataKit
	$(XCODEBUILD) -configuration Debug -destination 'platform=iOS Simulator,name=$(SIMULATOR),OS=latest' test

lint:
	Config/scripts/lint.sh
	Config/scripts/secret-scan.sh
