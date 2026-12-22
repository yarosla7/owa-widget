APP_NAME    := OWAWidget
APP_PATH    := .build/OWAPlanner.app
SRC_DIR     := OWAWidget
# Empty = host default (arm64 on Apple Silicon). Release packaging sets both macOS arches.
# The local check package can reuse the pinned dependencies on an offline Mac.
SWIFT ?= swift
SWIFT_BUILD_ARGS ?=
RELEASE_SWIFT_BUILD_ARGS := --arch arm64 --arch x86_64
ENTITLEMENTS := $(SRC_DIR)/OWAWidget-dev.entitlements
INFO_PLIST  := $(SRC_DIR)/Info.plist
CODE_SIGN_IDENTITY ?= -
APP_BUNDLE_ID_BASE := local.owawidget.planner
APP_BUNDLE_ID_DEV := $(APP_BUNDLE_ID_BASE).dev
APP_BUNDLE_ID ?= $(APP_BUNDLE_ID_BASE)
VERSION_FILE := VERSION
RELEASE_NOTES_FILE := RELEASE_NOTES.md
DIST_DIR := dist
WATCH_DEBOUNCE ?= 2

.PHONY: build bundle release-bundle validate-release-notes test release-package run kill clean watch logs help

## Validate latest release notes structure (RU/EN)
validate-release-notes:
	@./scripts/validate_release_notes.sh $(RELEASE_NOTES_FILE)

## Run the full unit-test suite (mandatory gate before release-package)
test:
	swift test $(SWIFT_BUILD_ARGS) 2>&1

## Compile Swift sources
build:
	$(SWIFT) build $(SWIFT_BUILD_ARGS) 2>&1

## Local in-place update for the existing macOS installation. Does not publish or install.
.PHONY: bundle-live
bundle-live:
	$(MAKE) bundle APP_PATH=Build/Live/OWAWidget.app APP_BUNDLE_ID=com.owawidget.MacOwaWidget

## Assemble .app bundle from compiled binary (native arch by default)
bundle: build
	@set -e; \
	BIN_DIR="$$($(SWIFT) build $(SWIFT_BUILD_ARGS) --show-bin-path)"; \
	BINARY="$$BIN_DIR/$(APP_NAME)"; \
	RESOURCE_BUNDLE="$$BIN_DIR/$(APP_NAME)_$(APP_NAME).bundle"; \
	mkdir -p $(APP_PATH)/Contents/MacOS; \
	mkdir -p $(APP_PATH)/Contents/Resources; \
	mkdir -p $(APP_PATH)/Contents/Frameworks; \
	rm -rf "$(APP_PATH)/$(APP_NAME)_$(APP_NAME).bundle"; \
	cp "$$BINARY" "$(APP_PATH)/Contents/MacOS/$(APP_NAME)"; \
	cp $(INFO_PLIST) $(APP_PATH)/Contents/; \
	cp LICENSE "$(APP_PATH)/Contents/Resources/LICENSE.txt"; \
	VERSION=$$(tr -d '[:space:]' < "$(VERSION_FILE)"); \
	[ -n "$$VERSION" ] || (echo "$(VERSION_FILE) is empty" && exit 1); \
	BUILD_NUMBER=$${LOCAL_BUILD_NUMBER:-$$(git rev-list --count HEAD 2>/dev/null || echo "1")}; \
	case "$$BUILD_NUMBER" in \
	  ''|*[!0-9]*) BUILD_NUMBER=1 ;; \
	esac; \
	/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $$VERSION" "$(APP_PATH)/Contents/Info.plist" >/dev/null 2>&1 || \
	  /usr/libexec/PlistBuddy -c "Add :CFBundleShortVersionString string $$VERSION" "$(APP_PATH)/Contents/Info.plist"; \
	/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $$BUILD_NUMBER" "$(APP_PATH)/Contents/Info.plist" >/dev/null 2>&1 || \
	  /usr/libexec/PlistBuddy -c "Add :CFBundleVersion string $$BUILD_NUMBER" "$(APP_PATH)/Contents/Info.plist"; \
	/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $(APP_BUNDLE_ID)" "$(APP_PATH)/Contents/Info.plist"; \
	if [ -d "$$RESOURCE_BUNDLE" ]; then cp -R "$$RESOURCE_BUNDLE" $(APP_PATH)/Contents/Resources/; fi
	@if [ -d "$(SRC_DIR)/Resources" ]; then cp -R $(SRC_DIR)/Resources/*.lproj $(APP_PATH)/Contents/Resources/; fi
	@if [ -f "$(SRC_DIR)/Resources/AppIcon.icns" ]; then cp "$(SRC_DIR)/Resources/AppIcon.icns" "$(APP_PATH)/Contents/Resources/AppIcon.icns"; fi
ifneq ($(APP_BUNDLE_ID),com.owawidget.MacOwaWidget)
	@mv "$(APP_PATH)/Contents/MacOS/$(APP_NAME)" "$(APP_PATH)/Contents/MacOS/OWAPlanner"
	@/usr/libexec/PlistBuddy -c "Set :CFBundleExecutable OWAPlanner" "$(APP_PATH)/Contents/Info.plist"
endif
	@if [ -n "$$OWA_UPDATE_PUBLIC_KEY" ]; then \
		printf '%s' "$$OWA_UPDATE_PUBLIC_KEY" | grep -Eq '^[A-Za-z0-9+/]{43}=$$' || exit 1; \
		/usr/libexec/PlistBuddy -c "Set :OWAUpdatePublicKey $$OWA_UPDATE_PUBLIC_KEY" "$(APP_PATH)/Contents/Info.plist"; fi
	@printf 'APPL????' > $(APP_PATH)/Contents/PkgInfo
	@if [ -d "$$($(SWIFT) build $(SWIFT_BUILD_ARGS) --show-bin-path)/KeyboardShortcuts_KeyboardShortcuts.bundle" ]; then \
		ditto "$$($(SWIFT) build $(SWIFT_BUILD_ARGS) --show-bin-path)/KeyboardShortcuts_KeyboardShortcuts.bundle" "$(APP_PATH)/Contents/Resources/KeyboardShortcuts_KeyboardShortcuts.bundle"; fi
	@rm -rf "$(APP_PATH)/Contents/Frameworks/Sparkle.framework"
	codesign --sign "$(CODE_SIGN_IDENTITY)" --entitlements $(ENTITLEMENTS) --force $(SIGN_OPTIONS) $(APP_PATH)
	@echo "✓ Bundle ready: $(APP_PATH)"

## Release .app bundle: universal binary (Apple Silicon + Intel)
release-bundle:
	@$(MAKE) bundle APP_PATH=Build/Live/OWAWidget.app APP_BUNDLE_ID=com.owawidget.MacOwaWidget SWIFT_BUILD_ARGS="-c release $(RELEASE_SWIFT_BUILD_ARGS)" SIGN_OPTIONS="--options runtime --timestamp"
	@lipo Build/Live/OWAWidget.app/Contents/MacOS/OWAWidget -verify_arch x86_64 arm64

## Build and sign a universal archive. Never publish here.
release-package: validate-release-notes test
	@test -f $(VERSION_FILE) || (echo "Missing $(VERSION_FILE)" && exit 1)
	@test -f $(RELEASE_NOTES_FILE) || (echo "Missing $(RELEASE_NOTES_FILE)" && exit 1)
	@bash scripts/package_release.sh

## Kill running instance
kill:
	@-pkill -x OWAPlanner 2>/dev/null; true

## Build, bundle and launch
run: kill
	@$(MAKE) bundle APP_BUNDLE_ID="$(APP_BUNDLE_ID_DEV)"
	open $(APP_PATH)

## Clean build artifacts
clean:
	swift package clean
	rm -rf $(APP_PATH)

## Auto-rebuild on .swift file changes (requires: brew install fswatch)
watch: run
	@which fswatch > /dev/null 2>&1 || (echo "Install: brew install fswatch" && exit 1)
	@echo "Watching $(SRC_DIR)/ for changes... (Ctrl+C to stop)"
	@set -u; \
	cleanup() { $(MAKE) --no-print-directory kill >/dev/null 2>&1 || true; }; \
	trap 'cleanup; exit 0' INT TERM; \
	trap cleanup EXIT; \
	fswatch -o \
	        --event Updated \
	        --event Created \
	        --event Removed \
	        --event Renamed \
	        -e ".*\.o$$" \
	        -e ".*\.d$$" \
	        -e ".*\.swp$$" \
	        $(SRC_DIR)/ | while IFS= read -r _; do \
	    while IFS= read -r -t $(WATCH_DEBOUNCE) _; do :; done; \
	    echo "\n──── change detected → rebuilding ────"; \
	    if $(MAKE) --no-print-directory run APP_BUNDLE_ID="$(APP_BUNDLE_ID_DEV)"; then \
	        echo "✓ Rebuild succeeded. Watching for next change..."; \
	    else \
	        echo "✗ Rebuild failed. Fix the error and save again to retry."; \
	    fi; \
	done

## Show recent diagnostic logs
logs:
	/usr/bin/log show --info --style compact --last 20m --predicate 'subsystem == "com.owawidget" && (category == "CalendarService" || category == "OWACalendarProvider" || category == "OWAClient")'

help:
	@echo "make build   — compile Swift sources"
	@echo "make release-package — universal (arm64+x86_64) zip + detached signature from VERSION"
	@echo "make run     — build, bundle and launch"
	@echo "make watch   — auto-rebuild on file changes"
	@echo "make logs    — show recent diagnostic logs"
	@echo "make clean   — remove build artifacts"
	@echo "make kill    — stop running instance"
	@echo "Local dev bundle id: $(APP_BUNDLE_ID_DEV)"
	@echo "Release bundle id: $(APP_BUNDLE_ID_BASE)"
	@echo "make run CODE_SIGN_IDENTITY='Apple Development: Name (TEAMID)' — launch with stable signing identity"
