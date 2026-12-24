# Marshal — an outgoing firewall, forked from LuLu.  See docs/BUILD.md.
#
#   make cert     once: the certificate the app and its extension are signed
#                 with (lib/make/cert.mk)
#   make          build Marshal.app, its network extension inside it
#   make run      build and open
#   make install  stop the running Marshal, install to /Applications, reopen
#   make icon     draw the app's icon again
#   make clean    remove build products
#   make test     release checks: test-build test-unit test-features test-ui
#                 (never part of all/run/install; run only for a release)
#
# Building, signing and installing are lib/make/app.mk's.

HERMIT_ROOT ?= $(abspath $(CURDIR)/../..)
IDENT         = MARSHAL
FRAMEWORKS    = Cocoa NetworkExtension SystemExtensions ServiceManagement Security \
                SystemConfiguration Carbon UniformTypeIdentifiers
SHARED_UI     = shared_ui shared_menus shared_tool_panel shared_commands shared_settings shared_sidebar
# The extension answers only a program signed with its own certificate, and
# macOS kills one with these entitlements that an Apple Development
# certificate signed without a provisioning profile.
SIGN_AS       = Marshal Dev
SIGN_OWN_ONLY = 1
SIGN_FLAGS    = --options runtime --entitlements build/marshal.entitlements
# macOS loads a system extension only from an app in /Applications.
INSTALL_DIR  ?= /Applications
BUILD_CHECK   = codesign --verify --strict $(EXT_BUNDLE) && plutil -lint $(EXT_CONTENTS)/Info.plist >/dev/null
include $(HERMIT_ROOT)/lib/make/app.mk
include $(HERMIT_ROOT)/lib/make/cert.mk

# ── Sources ───────────────────────────────────────────────────────────────
# LuLu's engine, in vendor/lulu: Extension/ is the extension, Shared/ is
# compiled into the app too.  Objects mirror their source's path.
LULU_SHARED_OBJS = $(patsubst %.m,build/%.o,$(wildcard vendor/lulu/Shared/*.m))
LULU_EXT_OBJS    = $(patsubst %.m,build/%.o,$(wildcard vendor/lulu/Extension/*.m))
# Ours, for the extension alone.
EXT_SRCS = src/peer_requirement.m

EXT_OBJS = $(LULU_EXT_OBJS) $(LULU_SHARED_OBJS) $(call objects,$(EXT_SRCS))
OBJS     = $(call objects,$(filter-out $(EXT_SRCS),$(wildcard src/*.m))) $(LULU_SHARED_OBJS) $(SHARED_UI_OBJS)
# What the tests link: all but main().
APP_OBJS = $(filter-out build/main.o,$(OBJS))

# ── Flags ─────────────────────────────────────────────────────────────────
# -fmodules: LuLu's headers use @import.
MFLAGS += -fmodules -isystem vendor/lulu/Shared

# LuLu's code is kept as published, so its warnings are upstream's to fix.
# It is built with -Wall less the kinds it raises, each one checked:
#   nonportable-include-path  "Consts.h" for consts.h
#   shadow-ivar               locals named like the property they fill
#   nonnull                   a timer and a date cleared with nil
#   nullability-completeness  one annotated method in FilterDataProvider.h
#   unused-label              bail: labels nothing jumps to
#   gnu-folding-constant      an array sized by a const variable
VENDOR_CFLAGS = -fobjc-arc -fmodules -O2 -mmacosx-version-min=$(MIN_MACOS) -MMD -MP \
                -Werror=unguarded-availability -Wall -Wno-nonportable-include-path \
                -Wno-shadow-ivar -Wno-nonnull -Wno-nullability-completeness -Wno-unused-label \
                -Wno-gnu-folding-constant \
                -I src -I vendor/lulu/Shared -I vendor/lulu/Extension

build/vendor/%.o: vendor/%.m $(MAKEFILES_USED)
	@mkdir -p $(dir $@)
	$(CC) $(VENDOR_CFLAGS) -c -o $@ $<

-include $(wildcard build/vendor/lulu/*/*.d)

$(APP_BIN): $(OBJS)

# ── The extension ─────────────────────────────────────────────────────────
EXT_ID       := $(call ident,MARSHAL_EXTENSION_ID)
EXT_BUNDLE    = $(CONTENTS)/Library/SystemExtensions/$(EXT_ID).systemextension
EXT_CONTENTS  = $(EXT_BUNDLE)/Contents
EXT_LIBS      = -lbsm $(addprefix -framework ,Cocoa NetworkExtension Security SystemConfiguration Carbon)

build/extension: $(EXT_OBJS)
	$(CC) $(LDFLAGS) -Wl,-no_adhoc_codesign -o $@ $^ $(EXT_LIBS)

# Both programs are in one app group, named for the app; the name of the
# extension's mach service has to start with it.
build/%.entitlements: resources/%.entitlements src/identity.h $(MAKEFILES_USED) | build
	@cp $< $@
	@plutil -insert 'com\.apple\.security\.application-groups' -json '["$(BUNDLE_ID)"]' $@

# The extension's bundle, signed before the app that holds it.  The service's
# name carries the version, so that an app never talks to an older extension
# that is still running.
define extension_bundle
	@rm -rf $(EXT_BUNDLE) && mkdir -p $(EXT_CONTENTS)/MacOS
	@cp build/extension $(EXT_CONTENTS)/MacOS/$(EXT_ID)
	@cp resources/extension_info.plist $(EXT_CONTENTS)/Info.plist
	@set -e; stamp() { plutil -replace "$$1" -string "$$2" $(EXT_CONTENTS)/Info.plist; }; \
	stamp CFBundleName "$(APP_NAME)"; \
	stamp CFBundleDisplayName "$(APP_NAME)"; \
	stamp CFBundleExecutable "$(EXT_ID)"; \
	stamp CFBundleIdentifier "$(EXT_ID)"; \
	stamp CFBundleShortVersionString "$(VERSION)"; \
	stamp CFBundleVersion "$(VERSION)"; \
	stamp LSMinimumSystemVersion "$(MIN_MACOS)"; \
	stamp NetworkExtension.NEMachServiceName "$(BUNDLE_ID).$(VERSION)"
	@codesign --force --options runtime --entitlements build/extension.entitlements \
	    --sign "$(CODESIGN_IDENTITY)" $(EXT_BUNDLE) 2>build/codesign.log \
	    || { cat build/codesign.log >&2; exit 1; }
endef

# ── Bundle ────────────────────────────────────────────────────────────────
$(BUNDLE): $(APP_BIN) build/extension build/marshal.entitlements build/extension.entitlements \
           resources/extension_info.plist $(BUNDLE_DEPS)
	$(begin_bundle)
	$(extension_bundle)
	$(end_bundle)

run: all
	@open $(BUNDLE)

# Draws resources/app_icon.png again, after a change to tools/draw_icon.m.
.PHONY: icon
icon: build/draw_icon
	build/draw_icon resources/app_icon.png

build/draw_icon: tools/draw_icon.m $(MAKEFILES_USED) | build
	$(CC) $(MFLAGS) $(LDFLAGS) -o $@ $< -framework Cocoa

# Installing without a certificate would give a firewall whose extension
# refuses its own app.
.PHONY: signed
install: signed
signed:
	@[ "$(CODESIGN_IDENTITY)" != "-" ] || { \
	    echo "$(APP_NAME) needs a certificate to be installed: run make cert, then make install"; exit 1; }

# ── Tests ─────────────────────────────────────────────────────────────────
# None talks to an extension or changes the Mac's network settings: the
# windows get a stand-in for it (tests/fake_engine.h).
TEST_ENV = HOME="$(TEST_HOME)" CFFIXED_USER_HOME="$(TEST_HOME)"

UNIT_BINS    = $(patsubst tests/unit/%.m,build/%,$(wildcard tests/unit/*_test.m))
FEATURE_BINS = $(patsubst tests/features/%.m,build/%,$(wildcard tests/features/*_test.m))
UI_CHECK     = build/ui_check

define link_test
	$(CC) $(MFLAGS) $(TEST_FLAGS) $(LDFLAGS) -o $@ $< $(APP_OBJS) $(LDLIBS)
endef

$(UNIT_BINS): build/%: tests/unit/%.m $(CHECK_H) $(APP_OBJS) $(MAKEFILES_USED) | build
	$(link_test)

$(FEATURE_BINS): build/%: tests/features/%.m $(CHECK_H) $(APP_OBJS) $(MAKEFILES_USED) | build
	$(link_test)

$(UI_CHECK): tests/ui/ui_check.m $(CHECK_H) $(APP_OBJS) $(MAKEFILES_USED) | build
	$(link_test)

test-unit: $(UNIT_BINS)
	$(call run_tests,$(UNIT_BINS))
	@echo "test-unit: ok"

test-features: $(FEATURE_BINS)
	$(call run_tests,$(FEATURE_BINS))
	@echo "test-features: ok"

test-ui: $(UI_CHECK)
	@rm -rf dev/snapshots && mkdir -p dev/snapshots
	$(call run_tests,$(UI_CHECK),$(CURDIR)/dev/snapshots)
	@echo "test-ui: ok"
