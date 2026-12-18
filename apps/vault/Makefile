# Vault — a KeePass-compatible password manager, forked from MacPass.
#
#   make          build Vault.app            make run      build and open
#   make install  stop the running Vault, install to ~/Applications, reopen
#   make clean    remove build products
#   make test     release checks: test-build test-unit test-features test-ui
#                 (never part of all/run/install; run only for a release)
#
# Everything is compiled from source with clang: Vault's own code in src/
# and the libraries it uses, vendored as plain files in vendor/ (see
# BUILD.md for where each came from). No Xcode, no Carthage.

APP      = Vault
BUNDLE   = $(APP).app
CONTENTS = $(BUNDLE)/Contents
MACOS    = $(CONTENTS)/MacOS
RSRC     = $(CONTENTS)/Resources

CC       = clang

# The version shown in the About panel; edit VERSION to change it.
VERSION := $(strip $(shell cat VERSION))

# Code-signing identity. macOS ties privacy grants (Accessibility, which
# Auto-Type needs) and the keychain items Touch ID unlock stores to the
# app's signature: for an ad-hoc ("-") signature that is the exact build, so
# every rebuild loses them; for a certificate it is the bundle ID plus
# certificate, which rebuilds keep. Defaults to the first "Apple
# Development" identity in the keychain, else ad hoc. Override with
#   make CODESIGN_IDENTITY="…"   (list: security find-identity -v -p codesigning)
#
# Only goals that build the bundle look the identity up.
SIGNING_GOALS := $(if $(MAKECMDGOALS),$(filter-out clean test test-unit test-features test-ui,$(MAKECMDGOALS)),all)
ifneq ($(SIGNING_GOALS),)
ifeq ($(origin CODESIGN_IDENTITY),undefined)
CODESIGN_IDENTITY := $(or $(shell security find-identity -v -p codesigning 2>/dev/null \
    | sed -n 's/.*"\(Apple Development: [^"]*\)".*/\1/p' | head -n 1),-)
endif

# build/codesign.id records the signing identity. When it changes it is
# rewritten (while the Makefile is read) and the bundle is backdated, which
# forces a re-sign; an unchanged identity triggers nothing.
$(shell mkdir -p build && (echo '$(CODESIGN_IDENTITY)' | cmp -s - build/codesign.id \
    || { echo '$(CODESIGN_IDENTITY)' > build/codesign.id; \
         [ -d $(BUNDLE) ] && touch -t 200001010000 $(BUNDLE); true; }))
endif

# ── Sources ───────────────────────────────────────────────────────────────
# The Hermit OS repository root (this app is apps/vault within it).
HERMIT_ROOT ?= $(abspath $(CURDIR)/../..)

# The interface the Hermit OS apps share (pinned edges, stacks, headings,
# the table that selects on mouse-down, the About panel, ...) lives in
# lib/shared_ui and is compiled in from source. Modules for parts of the
# interface Vault does not have are left out: the day planner and the
# Calendar it reads (EventKit), and Quick Task's system-wide shortcut.
SHARED_UI_DIR  ?= $(HERMIT_ROOT)/lib/shared_ui
SHARED_UI_SRCS  = $(filter-out %/shared_hotkey.m %/shared_day_planner.m %/shared_calendar.m,\
                    $(wildcard $(SHARED_UI_DIR)/src/*.m))
ifeq ($(SHARED_UI_SRCS),)
$(error $(SHARED_UI_DIR)/src has no sources: expected under lib/ in the Hermit OS repository, or set SHARED_UI_DIR)
endif

# Each vendored library keeps its upstream layout. Its headers are imported
# framework-style (<KeePassKit/KeePassKit.h>) and, inside the library, by
# bare name from any of its folders ("KPKNode.h"), so the build gathers
# links to every header of a library into one folder, build/include/<Lib>,
# and puts both build/include and that folder on the include path.
KEEPASSKIT_DIRS = vendor/keepasskit/KeePassKit vendor/keepasskit/ChaCha20 \
                  vendor/keepasskit/TwoFish vendor/argon2/include
KEEPASSKIT_SRCS = $(shell find vendor/keepasskit -name '*.m' -o -name '*.c') \
                  $(addprefix vendor/argon2/src/,argon2.c core.c encoding.c ref.c thread.c blake2/blake2b.c)
KISSXML_SRCS    = $(shell find vendor/kissxml -name '*.m')
TRANSFORMERKIT_SRCS = $(wildcard vendor/transformerkit/Sources/*.m)
HNHUI_SRCS      = $(shell find vendor/hnhui -name '*.m')
DDHOTKEY_SRCS   = $(wildcard vendor/ddhotkey/*.m)

VENDOR_SRCS = $(KEEPASSKIT_SRCS) $(KISSXML_SRCS) $(TRANSFORMERKIT_SRCS) \
              $(HNHUI_SRCS) $(DDHOTKEY_SRCS)
APP_SRCS    = $(wildcard src/*.m)

# Objects mirror their source path under build/obj, so two files of the
# same name in different libraries cannot collide.
obj_of      = $(patsubst %,build/obj/%.o,$(basename $(1)))
VENDOR_OBJS = $(call obj_of,$(VENDOR_SRCS))
APP_OBJS    = $(call obj_of,$(APP_SRCS)) \
              $(patsubst $(SHARED_UI_DIR)/src/%.m,build/obj/shared_ui/%.o,$(SHARED_UI_SRCS))
OBJS        = $(VENDOR_OBJS) $(APP_OBJS)
DEPS        = $(OBJS:.o=.d)

INCLUDE_LIBS = KeePassKit KissXML TransformerKit HNHUi DDHotKey
HEADERS_STAMP = build/include/.stamp

# Where each library's headers are gathered from.
headers_KeePassKit     = $(KEEPASSKIT_DIRS)
headers_KissXML        = vendor/kissxml/KissXML
headers_TransformerKit = vendor/transformerkit/Sources
headers_HNHUi          = vendor/hnhui/HNHUi
headers_DDHotKey       = vendor/ddhotkey

# ── Flags ─────────────────────────────────────────────────────────────────
# -Werror=unguarded-availability: an API newer than the deployment target
# without an @available check is a build error. -MMD -MP: header
# dependency files, so editing a header rebuilds its users. -fmodules:
# KeePassKit's headers use @import.
COMMON_CFLAGS = -fobjc-arc -fmodules -O2 -mmacosx-version-min=14.0 -MMD -MP \
                -Werror=unguarded-availability \
                -I build/include $(addprefix -I build/include/,$(INCLUDE_LIBS)) \
                -I $(shell xcrun --show-sdk-path)/usr/include/libxml2
# MacPass and DDHotKey were written against Xcode prefix headers that
# imported Cocoa into every file, and many of their files rely on it, so
# every Objective-C file gets Cocoa the same way.
OBJC_PREFIX   = -include Cocoa/Cocoa.h
CFLAGS        = $(COMMON_CFLAGS) $(OBJC_PREFIX) -Wall -Wextra -Wno-unused-parameter \
                -I src -I $(SHARED_UI_DIR)/src
# Vendored code is upstream's, kept as it was published so it can be
# compared and updated, so its warnings are upstream's to fix, not Vault's.
# It is built with -Wall less the kinds it raises, each one checked:
#   deprecated-declarations  upstream targets macOS 10.13, where they are not
#   incomplete-implementation  KPKSynchronizationChangesItem declares three
#                            constructors it never defines; nothing calls them
#   unused-but-set-variable, unused-property-ivar, unknown-pragmas,
#   nonportable-include-path, gnu-folding-constant  harmless leftovers
VENDOR_CFLAGS = $(COMMON_CFLAGS) -Wall -Wno-deprecated-declarations \
                -Wno-incomplete-implementation -Wno-unused-but-set-variable \
                -Wno-unused-property-ivar -Wno-unknown-pragmas \
                -Wno-nonportable-include-path -Wno-gnu-folding-constant

FRAMEWORKS = -framework Cocoa -framework Carbon -framework Quartz \
             -framework Security -framework CoreImage \
             -framework UniformTypeIdentifiers -framework LocalAuthentication \
             -framework UserNotifications -framework ScreenCaptureKit
LDFLAGS    = $(FRAMEWORKS) -lxml2

.PHONY: all run install clean test test-build test-unit test-features test-ui

all: $(BUNDLE)

# ── Bundle ────────────────────────────────────────────────────────────────
ICON_SRC = resources/app_icon.png
ICON     = build/app_icon.icns
ICONSET  = build/app_icon.iconset

# sips renders every iconset size from the 1024 px PNG and iconutil packs
# them; each render is retried, as sips now and then fails to rename its
# temporary file into the iconset.
$(ICON): $(ICON_SRC) | build
	@rm -rf $(ICONSET) && mkdir -p $(ICONSET)
	@render() { \
	    for try in 1 2 3; do \
	        sips -z $$1 $$1 $< --out "$$2" >/dev/null 2>&1 && [ -s "$$2" ] && return 0; \
	        sleep 1; \
	    done; \
	    echo "$@: could not render $$2 at $$1 px" >&2; \
	    return 1; \
	}; \
	for s in 16 32 128 256 512; do \
	    render $$s $(ICONSET)/icon_$${s}x$${s}.png || exit 1; \
	    render $$((s * 2)) $(ICONSET)/icon_$${s}x$${s}@2x.png || exit 1; \
	done
	@iconutil -c icns -o $@ $(ICONSET)

# The icon of .kdbx and .kdb files (Info.plist CFBundleTypeIconFile), packed
# from the hand-drawn sizes in resources/file_type_icon.iconset.
FILE_ICON = build/FileTypeIcon.icns

$(FILE_ICON): $(wildcard resources/file_type_icon.iconset/*.png) | build
	@iconutil -c icns -o $@ resources/file_type_icon.iconset

# Bundle resources: the localizations, the KeePass entry icons (loaded by
# name, so copied flat into Resources) and the plugin list.
# KeePassKit's Localizable.strings become their own table,
# KeePassKit.strings, so they do not replace Vault's.
LPROJ_DIRS = $(wildcard resources/*.lproj)
RESOURCE_FILES = $(shell find resources -type f -not -name '.DS_Store')

$(BUNDLE): $(MACOS)/$(APP) $(RESOURCE_FILES) VERSION $(ICON) $(FILE_ICON) Makefile
	@rm -rf $(RSRC) && mkdir -p $(RSRC)
	@cp resources/Info.plist $(CONTENTS)/Info.plist
	@plutil -replace CFBundleShortVersionString -string "$(VERSION)" $(CONTENTS)/Info.plist
	@plutil -replace CFBundleVersion -string "$(VERSION)" $(CONTENTS)/Info.plist
	@cp -RX $(LPROJ_DIRS) resources/icons/*.pdf resources/plugins.json $(ICON) $(FILE_ICON) $(RSRC)/
	@for d in vendor/keepasskit/KeePassKit/Localization/*.lproj; do \
	    mkdir -p $(RSRC)/$$(basename $$d) && \
	    cp -X $$d/Localizable.strings $(RSRC)/$$(basename $$d)/KeePassKit.strings; \
	done
	@codesign --force --sign "$(CODESIGN_IDENTITY)" \
	    --entitlements resources/vault.entitlements $(BUNDLE)
	@touch $(BUNDLE)

$(MACOS)/$(APP): $(OBJS)
	@mkdir -p $(MACOS)
	$(CC) $(LDFLAGS) -mmacosx-version-min=14.0 -o $@ $^

# ── Compiling ─────────────────────────────────────────────────────────────
# The header folders are rebuilt whenever a header is added or removed
# (the stamp depends on the list of headers, via the Makefile's view of it).
ALL_VENDOR_HEADERS = $(shell find vendor -name '*.h')

$(HEADERS_STAMP): $(ALL_VENDOR_HEADERS) Makefile
	@rm -rf build/include
	@$(foreach lib,$(INCLUDE_LIBS),\
	    mkdir -p build/include/$(lib) && \
	    find $(headers_$(lib)) -name '*.h' -exec ln -sf "$(CURDIR)/{}" build/include/$(lib)/ \; && ) true
	@touch $@

# Every object also depends on the Makefile, so flag changes rebuild it.
build/obj/src/%.o: src/%.m $(HEADERS_STAMP) Makefile
	@mkdir -p $(@D)
	$(CC) $(CFLAGS) -c -o $@ $<

build/obj/shared_ui/%.o: $(SHARED_UI_DIR)/src/%.m Makefile
	@mkdir -p $(@D)
	$(CC) $(CFLAGS) -c -o $@ $<

build/obj/vendor/%.o: vendor/%.m $(HEADERS_STAMP) Makefile
	@mkdir -p $(@D)
	$(CC) $(VENDOR_CFLAGS) $(OBJC_PREFIX) -c -o $@ $<

build/obj/vendor/%.o: vendor/%.c $(HEADERS_STAMP) Makefile
	@mkdir -p $(@D)
	$(CC) $(VENDOR_CFLAGS) -c -o $@ $<

-include $(DEPS)

build:
	@mkdir -p build

run: all
	@open $(BUNDLE)

# Per-user install, no sudo. A running installed copy is sent SIGTERM (it
# saves and quits), killed with SIGKILL if still alive after 5 s, and
# reopened after the copy. The old bundle is removed first because
# `cp -R` into an existing bundle would nest the new one inside it.
INSTALL_DIR   = $(HOME)/Applications
INSTALLED_BIN = $(INSTALL_DIR)/$(BUNDLE)/Contents/MacOS/$(APP)

install: all
	@mkdir -p "$(INSTALL_DIR)"
	@running=0; \
	if pgrep -qxf "$(INSTALLED_BIN)"; then \
	    running=1; \
	    pkill -TERM -xf "$(INSTALLED_BIN)"; \
	    for i in 1 2 3 4 5 6 7 8 9 10; do \
	        pgrep -qxf "$(INSTALLED_BIN)" || break; sleep 0.5; \
	    done; \
	    pkill -KILL -xf "$(INSTALLED_BIN)" 2>/dev/null; \
	    echo "Stopped the running $(APP)"; \
	fi; \
	rm -rf "$(INSTALL_DIR)/$(BUNDLE)" && \
	cp -R $(BUNDLE) "$(INSTALL_DIR)/$(BUNDLE)" && \
	echo "Installed to $(INSTALL_DIR)/$(BUNDLE)" && \
	if [ $$running = 1 ]; then open "$(INSTALL_DIR)/$(BUNDLE)" && echo "Reopened $(APP)"; fi

clean:
	@rm -rf build $(BUNDLE)
