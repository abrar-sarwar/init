# InIt developer entry points. Run `make help`.
SIMULATOR ?= iPhone 16
SCHEME    ?= InIt-Development
DERIVED   ?= build/DerivedData

.PHONY: help bootstrap generate build test package-build package-test lint format clean

help: ## Show this help
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-16s\033[0m %s\n", $$1, $$2}'

bootstrap: ## Install tooling via Homebrew (XcodeGen, SwiftFormat, SwiftLint*)
	brew bundle --file=Brewfile || true
	@command -v swiftlint >/dev/null || echo "⚠️  SwiftLint missing. Install with 'brew install swiftlint' (needs a full Xcode install)."

generate: ## Generate InIt.xcodeproj from project.yml
	xcodegen generate --spec project.yml

build: generate ## Build the iOS app for the simulator
	xcodebuild -project InIt.xcodeproj -scheme $(SCHEME) -configuration Debug-Development \
		-destination 'platform=iOS Simulator,name=$(SIMULATOR)' -derivedDataPath $(DERIVED) build | tail -40

test: generate ## Run app unit + UI tests on the simulator
	xcodebuild -project InIt.xcodeproj -scheme $(SCHEME) \
		-destination 'platform=iOS Simulator,name=$(SIMULATOR)' -derivedDataPath $(DERIVED) test | tail -60

package-build: ## Build Packages/InItKit with SwiftPM (works without Xcode)
	scripts/package-test.sh build

package-test: ## Test Packages/InItKit with SwiftPM (works without Xcode)
	scripts/package-test.sh test

lint: ## SwiftLint (when installed) + SwiftFormat (lint mode)
	@if command -v swiftlint >/dev/null; then \
		echo "swiftlint $$(swiftlint --version)"; \
		swiftlint lint --quiet --reporter summary || echo "⚠️  swiftlint reported violations (known baseline, see docs/DEVELOPMENT_SETUP.md); not failing make lint"; \
	else \
		echo "⚠️  swiftlint not installed; skipping (brew install swiftlint)"; \
	fi
	swiftformat --lint .

format: ## Apply SwiftFormat
	swiftformat .

clean: ## Remove generated project and build output
	rm -rf InIt.xcodeproj build Packages/InItKit/.build
