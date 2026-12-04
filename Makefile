SHELL := /bin/bash
.SHELLFLAGS := -o pipefail -c

# Thin wrapper around XcodeGen + xcodebuild. The app name comes from Config/App.xcconfig.
APP_NAME := $(shell sed -n 's/^APP_NAME[[:space:]]*=[[:space:]]*//p' Config/App.xcconfig)
export APP_NAME

PROJECT     := $(APP_NAME).xcodeproj
DERIVED     := build
DEBUG_APP   := $(DERIVED)/Build/Products/Debug/$(APP_NAME).app
RELEASE_APP := $(DERIVED)/Build/Products/Release/$(APP_NAME).app
XCB         := xcodebuild -project $(PROJECT) -scheme $(APP_NAME) -derivedDataPath $(DERIVED) \
               -destination 'platform=macOS,arch=arm64'

.PHONY: gen build run test release dist icon clean check-xcodegen

check-xcodegen:
	@command -v xcodegen >/dev/null 2>&1 || { echo "xcodegen not found. Install it with: brew install xcodegen"; exit 1; }

gen: check-xcodegen
	@xcodegen generate --quiet
	@echo "Generated $(PROJECT)"

build: gen
	$(XCB) -configuration Debug build -quiet

run: build
	-@pkill -x "$(APP_NAME)" 2>/dev/null; sleep 0.5
	open "$(DEBUG_APP)"

test: gen
	$(XCB) -configuration Debug test 2>&1 | grep -E '✔|✘|error:|Test run|BUILD FAILED|TEST FAILED' | grep -v '^\s*$$'

# Release build, then replace /Applications/<name>.app (quits a running copy first).
release: gen
	$(XCB) -configuration Release build -quiet
	-@osascript -e 'quit app "$(APP_NAME)"' 2>/dev/null; sleep 1
	rm -rf "/Applications/$(APP_NAME).app"
	ditto "$(RELEASE_APP)" "/Applications/$(APP_NAME).app"
	@echo "Installed /Applications/$(APP_NAME).app"

# Notarized zip for downloading (GitHub release / Homebrew). Needs a paid team; see Scripts/dist.sh.
dist: gen
	Scripts/dist.sh

# Regenerates the AppIcon PNGs from Scripts/make-icon.swift.
icon:
	swift Scripts/make-icon.swift Sources/Resources/Assets.xcassets/AppIcon.appiconset

clean:
	rm -rf "$(DERIVED)" "$(PROJECT)"
