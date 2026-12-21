APP       := go_fish.app
BIN       := $(APP)/Contents/MacOS/go_fish
PLIST     := $(APP)/Contents/Info.plist
# What Contents/Resources holds: the packed icon, plus the two PNGs the code
# loads by name (app_icon.png for the menu-bar hook, maui.png for About).
RES       := $(APP)/Contents/Resources/app_icon.icns \
             $(APP)/Contents/Resources/app_icon.png \
             $(APP)/Contents/Resources/maui.png
CERT_NAME := go_fish Dev
INSTALL_DIR := $(HOME)/Applications

# The bundle version (CFBundleShortVersionString), shown in the About window;
# edit VERSION to change it.
VERSION   := $(strip $(shell cat VERSION))

# The Settings window and the helpers it is built with are lib/shared_ui's,
# compiled in from source like every Hermit OS app's (shared_settings.h).
HERMIT_ROOT   ?= $(abspath $(CURDIR)/../..)
SHARED_UI_DIR ?= $(HERMIT_ROOT)/lib/shared_ui
SHARED_UI_SRCS := $(SHARED_UI_DIR)/src/shared_ui.m $(SHARED_UI_DIR)/src/shared_tool_panel.m \
                  $(SHARED_UI_DIR)/src/shared_settings.m
ifneq ($(words $(wildcard $(SHARED_UI_SRCS))),$(words $(SHARED_UI_SRCS)))
$(error $(SHARED_UI_DIR)/src is missing sources: expected under lib/ in the Hermit OS repository, or set SHARED_UI_DIR)
endif

SRCS    := src/main.m src/cocoa.m src/switcher.m
CFLAGS  := -fobjc-arc -Wall -Wno-deprecated-declarations -O2 -I $(SHARED_UI_DIR)/src
FWORKS  := -framework Cocoa \
           -framework UniformTypeIdentifiers \
           -framework Carbon \
           -framework ApplicationServices \
           -framework CoreGraphics \
           -framework CoreServices

TEST_BIN := build/switcher_test

.PHONY: all clean run cert test install

all: $(APP)

include $(HERMIT_ROOT)/lib/make/app_icon.mk

build:
	@mkdir -p build

# Create a stable self-signed code-signing certificate in the login keychain.
# Run once: after this, Accessibility permissions survive every rebuild.
# On first use codesign may show "wants to use keychain" — click Always Allow.
cert:
	@if security find-identity -v -p codesigning 2>/dev/null | grep -q '"$(CERT_NAME)"'; then \
		echo "Certificate '$(CERT_NAME)' already exists — nothing to do."; \
	else \
		echo "Creating local code-signing certificate '$(CERT_NAME)'..."; \
		T=$$(mktemp -d); \
		printf '[req]\ndistinguished_name=dn\nx509_extensions=ext\nprompt=no\n[dn]\nCN=$(CERT_NAME)\n[ext]\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=critical,codeSigning\n' > $$T/cfg; \
		openssl req -new -x509 -newkey rsa:2048 -nodes \
			-keyout $$T/key.pem -out $$T/cert.pem \
			-days 3650 -config $$T/cfg 2>/dev/null; \
		openssl pkcs12 -export \
			-inkey $$T/key.pem -in $$T/cert.pem \
			-out $$T/cert.p12 -passout pass:gofish \
			-keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1 2>/dev/null; \
		security import $$T/cert.p12 \
			-k ~/Library/Keychains/login.keychain-db \
			-P 'gofish' -T /usr/bin/codesign; \
		security add-trusted-cert -r trustRoot -p codeSign \
			-k ~/Library/Keychains/login.keychain-db $$T/cert.pem; \
		rm -rf $$T; \
		echo "Done. Rebuild the app to use it."; \
	fi

# Top-level phony depends on the binary, plist, and resources.
# Signs with the stable local cert if it exists; falls back to ad-hoc and
# reminds the user to run 'make cert' once if they want permissions to persist.
$(APP): $(BIN) $(PLIST) $(RES)
	@if security find-identity -v -p codesigning 2>/dev/null | grep -q '"$(CERT_NAME)"'; then \
		codesign --force --deep --sign "$(CERT_NAME)" $@; \
	else \
		codesign --force --deep --sign - $@ 2>/dev/null || true; \
		echo "Tip: run 'make cert' once so Accessibility permissions survive rebuilds."; \
	fi
	@echo "Built $@"
	@echo "Run with: open $@   (or: ./$(BIN) for console logs)"

# Compile go_fish's three translation units and the shared ones in one clang
# invocation.  Depends on all ObjC sources.
$(BIN): $(SRCS) $(SHARED_UI_SRCS) $(wildcard $(SHARED_UI_DIR)/src/*.h) Makefile | $(APP)/Contents/MacOS
	clang $(CFLAGS) $(FWORKS) $(SRCS) $(SHARED_UI_SRCS) -o $@

# Bundle directories are created as order-only prerequisites.
$(APP)/Contents $(APP)/Contents/MacOS $(APP)/Contents/Resources:
	mkdir -p $@

# Info.plist is copied from resources/ and given the version from VERSION.
$(PLIST): resources/Info.plist VERSION | $(APP)/Contents
	cp $< $@
	plutil -replace CFBundleShortVersionString -string "$(VERSION)" $@
	plutil -replace CFBundleVersion -string "$(VERSION)" $@

# The icon is packed by lib/make/app_icon.mk into $(ICON); the bundle gets a
# copy, and the PNGs go in as they are.
$(APP)/Contents/Resources/app_icon.icns: $(ICON) | $(APP)/Contents/Resources
	cp $< $@

$(APP)/Contents/Resources/%.png: resources/%.png | $(APP)/Contents/Resources
	cp $< $@

run: all
	open $(APP)

# Install the freshly built bundle into ~/Applications, replacing any existing
# copy. Running instances are stopped first so the old binary isn't in use;
# pkill -x matches the exact process name, so other processes are untouched.
install: all
	-pkill -x go_fish
	mkdir -p $(INSTALL_DIR)
	rm -rf $(INSTALL_DIR)/$(APP)
	ditto $(APP) $(INSTALL_DIR)/$(APP)
	@echo "Installed $(INSTALL_DIR)/$(APP)"

# Switcher state-machine tests. Links the real src/switcher.m against stub
# gf_* backend functions (tests/unit/switcher_test.m), so no AX permission, no
# window server, and no UI are involved.
test: $(TEST_BIN)
	@./$(TEST_BIN)

$(TEST_BIN): tests/unit/switcher_test.m src/switcher.m src/switcher.h src/cocoa.h | build
	clang $(CFLAGS) -framework Foundation tests/unit/switcher_test.m src/switcher.m -o $@

clean:
	rm -rf $(APP) build
