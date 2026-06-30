# VoiceInput Makefile
APP_NAME = VoiceInput
BUNDLE_ID = com.voiceinput.app
SCHEME = VoiceInput
BUILD_DIR = .build
RELEASE_DIR = $(BUILD_DIR)/release
APP_BUNDLE = $(BUILD_DIR)/$(APP_NAME).app

# Code signing identity (use ad-hoc by default)
SIGN_IDENTITY ?= -

.PHONY: build run install clean

build:
	@echo "==> Compiling (release)..."
	@swift build -c release
	@echo "==> Building .app bundle..."
	@mkdir -p $(APP_BUNDLE)/Contents/MacOS
	@mkdir -p $(APP_BUNDLE)/Contents/Resources
	@cp $(RELEASE_DIR)/$(APP_NAME) $(APP_BUNDLE)/Contents/MacOS/$(APP_NAME)
	@cp Info.plist $(APP_BUNDLE)/Contents/Info.plist
	@cp VoiceInput.entitlements $(APP_BUNDLE)/Contents/$(APP_NAME).entitlements
	@echo "==> Code signing..."
	@codesign --force --deep --sign "$(SIGN_IDENTITY)" \
		--entitlements VoiceInput.entitlements \
		--options runtime \
		$(APP_BUNDLE)
	@echo "✓ Built $(APP_BUNDLE)"

run: build
	@echo "==> Running..."
	@open $(APP_BUNDLE)

install: build
	@echo "==> Installing to /Applications..."
	@rm -rf /Applications/$(APP_NAME).app
	@cp -R $(APP_BUNDLE) /Applications/
	@echo "✓ Installed to /Applications/$(APP_NAME).app"

clean:
	@echo "==> Cleaning..."
	@rm -rf $(BUILD_DIR)
	@swift package clean
	@echo "✓ Cleaned"
