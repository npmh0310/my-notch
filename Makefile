# Build:   make build   (Debug, for development)
# Install: make install (Release, copied to ~/Applications, starts at login)
XCODEBUILD := xcodebuild -project MyNotch.xcodeproj -scheme MyNotch -derivedDataPath build -quiet
DEBUG_APP := build/Build/Products/Debug/MyNotch.app
RELEASE_APP := build/Build/Products/Release/MyNotch.app
INSTALL_DIR := $(HOME)/Applications

.PHONY: gen build test run install uninstall clean sign hooks

# Signs with "MyNotch Local Signing" (scripts/make-signing-cert.sh) when it exists, so macOS keeps
# permissions across rebuilds. Without it the build stays ad-hoc and asks again after each build.
SIGN_ID := MyNotch Local Signing
define resign
	@if security find-identity -p codesigning | grep -q "$(SIGN_ID)"; then \
		codesign --force --deep --sign "$(SIGN_ID)" "$(1)" && echo "Signed with $(SIGN_ID)"; \
	else echo "Ad-hoc build: run scripts/make-signing-cert.sh once to keep permissions across builds."; fi
endef


gen:
	xcodegen generate --quiet

build: gen
	$(XCODEBUILD) -configuration Debug build

test: gen
	$(XCODEBUILD) -configuration Debug test

sign:
	$(call resign,$(DEBUG_APP))

run: build sign
	-pkill -x MyNotch
	@while pgrep -x MyNotch >/dev/null; do sleep 0.2; done
	open $(DEBUG_APP)

# Launch at login points at this copy, so always run the installed app day to day.
install: gen
	$(XCODEBUILD) -configuration Release build
	$(call resign,$(RELEASE_APP))
	-pkill -x MyNotch
	mkdir -p $(INSTALL_DIR)
	rm -rf $(INSTALL_DIR)/MyNotch.app
	cp -R $(RELEASE_APP) $(INSTALL_DIR)/MyNotch.app
	open $(INSTALL_DIR)/MyNotch.app
	@echo "MyNotch installed to $(INSTALL_DIR)/MyNotch.app"

uninstall:
	-pkill -x MyNotch
	rm -rf $(INSTALL_DIR)/MyNotch.app
	@echo "Removed the app. Settings and cached usage stay in ~/Library/Application Support/MyNotch;"
	@echo "delete that folder and run 'defaults delete local.personal.MyNotch' to remove them too."

# Agent status in Tools › Agents: adds MyNotch's hook to ~/.claude and ~/.codex (next to Orca's).
hooks:
	/usr/bin/python3 scripts/install-agent-hooks.py

clean:
	rm -rf build MyNotch.xcodeproj
