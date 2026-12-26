SWIFT_DIRS := Comalito ComalitoKit/Package.swift ComalitoKit/Sources ComalitoKit/Tests
SIMULATOR ?= iPhone 17

.PHONY: setup format lint test test-models test-server build server testflight

setup: ## Install backend packages and the pre-commit hook
	git config core.hooksPath .githooks
	cd backend && bun install --frozen-lockfile

format: ## Format everything
	swift format format --in-place --recursive --parallel $(SWIFT_DIRS)
	cd backend && bun run check:write

lint: ## Check formatting and lint rules
	swift format lint --strict --recursive --parallel $(SWIFT_DIRS)
	cd backend && bun run check && bun run typecheck

test: ## Fast tests for the Swift package and the backend
	cd ComalitoKit && swift test
	cd backend && bun run test

test-models: ## Tests against the real speech and language models. Needs Apple Intelligence on this Mac
	cd ComalitoKit && COMALITO_TEST_MODELS=1 swift test --filter OnDeviceModelTests

test-server: ## Tests with two phones against `make server`, which must be running
	cd ComalitoKit && COMALITO_TEST_SERVER=http://localhost:8787 swift test --filter ServerTests

build: ## Build the app for the simulator
	xcodebuild build -project Comalito.xcodeproj -scheme Comalito -destination 'platform=iOS Simulator,name=$(SIMULATOR)' -derivedDataPath build -quiet CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=

server: ## Run the backend locally on port 8787
	cd backend && bun run migrate:local && bun run dev

testflight: ## Archive a release build that uses the sandbox and upload it to TestFlight
	rm -rf build/TestFlight
	xcodebuild archive -project Comalito.xcodeproj -scheme Comalito -destination 'generic/platform=iOS' -archivePath build/TestFlight/Comalito.xcarchive -derivedDataPath build -allowProvisioningUpdates -quiet COMALITO_API_URL=https://comalito-sandbox.chrisgo.dev
	xcodebuild -exportArchive -archivePath build/TestFlight/Comalito.xcarchive -exportOptionsPlist Config/TestFlight.plist -exportPath build/TestFlight -allowProvisioningUpdates
