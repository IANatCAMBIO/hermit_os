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
# docs/BUILD.md for where each came from). No Xcode, no Carthage.

APP      = Vault
BUNDLE   = $(APP).app
CONTENTS = $(BUNDLE)/Contents
MACOS    = $(CONTENTS)/MacOS
RSRC     = $(CONTENTS)/Resources

CC       = clang

# The bundle version (CFBundleShortVersionString); edit VERSION to change it.
# The About panel shows the build time instead, stamped as VaultBuildDate.
VERSION := $(strip $(shell cat VERSION))

# Code-signing identity. macOS ties privacy grants (Accessibility and
# Screen Recording, which Auto-Type needs) to the app's signature: for an
# ad-hoc ("-") signature that is the exact build, so every rebuild loses
# them; for a certificate it is the bundle ID plus certificate, which
# rebuilds keep. Defaults to the first "Apple
# Development" identity in the keychain, else ad hoc. Override with
#   make CODESIGN_IDENTITY="…"   (list: security find-identity -v -p codesigning)
#
# Only goals that may build the bundle look the identity up: every one but
# `make clean` (the test programs borrow the bundle's resources, so the
# test targets build it too; test-build builds a copy, which signs itself).
SIGNING_GOALS := $(if $(MAKECMDGOALS),$(filter-out clean test-build,$(MAKECMDGOALS)),all)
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

# Browser fills sign-ins from Vault (src/browser_fill.m) over the protocol
# in lib/vault_fill, one header. Vault answers only Browser, named by the
# bundle identifier Browser's own identity.h spells, read from there so it
# is written once. What Vault proves about its database
# (src/contents_proof.m) goes into the shared database, for Hermit OS
# Database Manager, through lib/vault_proof, one header, and
# lib/shared_data, compiled in from source. SQLite is MacPorts', the build
# every process on that file must run.
PKGCONF    := $(shell command -v pkg-config 2>/dev/null || echo /opt/local/bin/pkg-config)
SQLITE_CFLAGS := $(shell $(PKGCONF) --cflags sqlite3)
# Linked in whole, so that opening the passwords never depends on MacPorts
# being there.
SQLITE_LIBS   := $(wildcard $(shell $(PKGCONF) --variable=libdir sqlite3)/libsqlite3.a) -lz
ifeq ($(SQLITE_LIBS),-lz)
$(error sqlite3 not found by $(PKGCONF): sudo port install sqlite3 pkgconf)
endif
# Linked for the build machine's macOS: MacPorts builds SQLite for it.
LINK_MACOS := $(shell sw_vers -productVersion | cut -d. -f1).0
VAULT_FILL_DIR   ?= $(HERMIT_ROOT)/lib/vault_fill
VAULT_PROOF_DIR  ?= $(HERMIT_ROOT)/lib/vault_proof
SHARED_DATA_DIR  ?= $(HERMIT_ROOT)/lib/shared_data
BROWSER_IDENTITY ?= $(HERMIT_ROOT)/apps/browser/src/identity.h
BROWSER_FILL_CLIENT_ID := $(shell sed -n 's/^\#define BROWSER_BUNDLE_ID *"\(.*\)"/\1/p' $(BROWSER_IDENTITY) 2>/dev/null)
ifeq ($(BROWSER_FILL_CLIENT_ID),)
$(error $(BROWSER_IDENTITY) does not define BROWSER_BUNDLE_ID: expected apps/browser in the Hermit OS repository, or set BROWSER_IDENTITY)
endif

# Objects mirror their source path under build/obj, so two files of the
# same name in different libraries cannot collide.
obj_of      = $(patsubst %,build/obj/%.o,$(basename $(1)))
VENDOR_OBJS = $(call obj_of,$(VENDOR_SRCS))
APP_OBJS    = $(call obj_of,$(APP_SRCS)) \
              $(patsubst $(SHARED_UI_DIR)/src/%.m,build/obj/shared_ui/%.o,$(SHARED_UI_SRCS)) \
              build/obj/shared_db.o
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
                -I src -I $(SHARED_UI_DIR)/src -I $(VAULT_FILL_DIR)/src -I $(VAULT_PROOF_DIR)/src -I $(SHARED_DATA_DIR)/src $(SQLITE_CFLAGS) \
                -DBROWSER_FILL_CLIENT_ID='"$(BROWSER_FILL_CLIENT_ID)"'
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
             -framework UniformTypeIdentifiers \
             -framework UserNotifications -framework ScreenCaptureKit
LDFLAGS    = $(FRAMEWORKS) -lxml2 $(SQLITE_LIBS) -mmacosx-version-min=$(LINK_MACOS)

.PHONY: all run install clean test test-build test-unit test-features test-ui

all: $(BUNDLE)

# ── Bundle ────────────────────────────────────────────────────────────────
# The app icon, build/app_icon.icns ($(ICON)), is built from
# resources/app_icon.png by the recipe every Hermit OS app shares. Included
# after `all` so that stays the default goal.
include $(HERMIT_ROOT)/lib/make/app_icon.mk

# Bundle resources: the localizations, the KeePass entry icons (loaded by
# name, so copied flat into Resources), the plugin list and the menu bar's
# chest (the app icon's artwork cropped to its edges, as the menu bar item
# shows it larger than the icon's margin would allow). $(KEY_ICON), the
# key, is the icon of .keyx files (Info.plist names it).
# KeePassKit's Localizable.strings become their own table,
# KeePassKit.strings, so they do not replace Vault's.
KEY_ICON = build/key_file_icon.icns
LPROJ_DIRS = $(wildcard resources/*.lproj)
RESOURCE_FILES = $(shell find resources -type f -not -name '.DS_Store')

$(BUNDLE): $(MACOS)/$(APP) $(RESOURCE_FILES) VERSION $(ICON) $(KEY_ICON) Makefile
	@rm -rf $(RSRC) && mkdir -p $(RSRC)
	@cp resources/Info.plist $(CONTENTS)/Info.plist
	@plutil -replace CFBundleShortVersionString -string "$(VERSION)" $(CONTENTS)/Info.plist
	@plutil -replace CFBundleVersion -string "$(VERSION)" $(CONTENTS)/Info.plist
	@plutil -replace LSMinimumSystemVersion -string "$(LINK_MACOS)" $(CONTENTS)/Info.plist
	@plutil -replace VaultBuildDate -string "$$(date -u +%Y-%m-%dT%H:%M:%SZ)" $(CONTENTS)/Info.plist
	@cp -RX $(LPROJ_DIRS) resources/icons/*.pdf resources/plugins.json resources/menu_bar_icon.png $(ICON) $(KEY_ICON) $(RSRC)/
	@for d in vendor/keepasskit/KeePassKit/Localization/*.lproj; do \
	    mkdir -p $(RSRC)/$$(basename $$d) && \
	    cp -X $$d/Localizable.strings $(RSRC)/$$(basename $$d)/KeePassKit.strings; \
	done
	@codesign --force --sign "$(CODESIGN_IDENTITY)" \
	    --entitlements resources/vault.entitlements $(BUNDLE)
	@touch $(BUNDLE)

$(MACOS)/$(APP): $(OBJS)
	@mkdir -p $(MACOS)
	$(CC) $(LDFLAGS) -o $@ $^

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

# The client's identifier is compiled into browser_fill.o.
build/obj/src/browser_fill.o: $(BROWSER_IDENTITY)

build/obj/shared_db.o: $(SHARED_DATA_DIR)/src/shared_db.c Makefile
	@mkdir -p $(@D)
	$(CC) -std=c11 -O2 -Wall -Wextra -mmacosx-version-min=14.0 -MMD -MP $(SQLITE_CFLAGS) -c -o $@ $<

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

# Launch Services keeps every Vault bundle it has seen, all with the same
# bundle identifier, and may take the document types and their icons from
# any of them: an old copy in the build tree once kept MacPass's padlock on
# .kdbx files. So install registers the installed bundle and forgets the
# ones in the build tree, and test-build forgets its scratch bundle.
LSREGISTER = /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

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
	$(LSREGISTER) -u "$(CURDIR)/$(BUNDLE)" "$(CURDIR)/$(SCRATCH_BUILD)/$(BUNDLE)" 2>/dev/null; \
	$(LSREGISTER) -f "$(INSTALL_DIR)/$(BUNDLE)" && \
	if [ $$running = 1 ]; then open "$(INSTALL_DIR)/$(BUNDLE)" && echo "Reopened $(APP)"; fi

# ── Release checks ───────────────────────────────────────────────────────
# Not dependencies of all/run/install: they run only when asked for (a
# release). `make test` runs all four; each is also a target of its own.
# Tests touch only scratch data under build/tests and a preference domain
# of their own, never the user's databases or Vault's settings (see
# tests/check.h). `make clean` removes all of it.
TEST_DIR = build/tests

test: test-build test-unit test-features test-ui
	@echo "all release checks passed"

# test-build: a from-scratch build of a copy of the sources in
# build/test-build has zero warnings, and its bundle is sound (valid
# Info.plist, executable present, signature verifies). A copy, so neither
# the bundle here (which may be running) nor these objects are touched.
SCRATCH_BUILD = build/test-build

test-build:
	@rm -rf $(SCRATCH_BUILD) && mkdir -p $(SCRATCH_BUILD)
	@cp -RX Makefile VERSION src resources vendor $(SCRATCH_BUILD)/
	@$(MAKE) -C $(SCRATCH_BUILD) -j$$(sysctl -n hw.ncpu) HERMIT_ROOT=$(HERMIT_ROOT) all \
	    > $(SCRATCH_BUILD)/build.log 2>&1 || { cat $(SCRATCH_BUILD)/build.log; exit 1; }
	@! grep -q 'warning:' $(SCRATCH_BUILD)/build.log || \
	    { grep 'warning:' $(SCRATCH_BUILD)/build.log; echo "test-build: warnings"; exit 1; }
	@plutil -lint $(SCRATCH_BUILD)/$(CONTENTS)/Info.plist >/dev/null
	@test -x $(SCRATCH_BUILD)/$(MACOS)/$(APP)
	@codesign --verify --strict $(SCRATCH_BUILD)/$(BUNDLE)
	@$(LSREGISTER) -u "$(CURDIR)/$(SCRATCH_BUILD)/$(BUNDLE)" 2>/dev/null; true
	@echo "test-build: ok"

# Every test program is a plain main() (tests/check.h is the harness)
# linked against all of Vault's objects but main.o, vendored libraries and
# shared_ui included; the list goes to the linker in a file, it is long.
# Each runs from a bundle of its own under build/tests: its Info.plist is
# Vault's with its own identifier (so its settings are its own) and no
# document or type declarations (so Launch Services never offers it for a
# database), and its Resources are a link to Vault.app's, so localized
# strings, the entry icons and plugins.json load as they do in Vault.
TEST_OBJS     = $(filter-out build/obj/src/main.o,$(OBJS))
TEST_OBJLIST  = $(TEST_DIR)/objects.list
TEST_CFLAGS   = $(filter-out -MMD -MP -mmacosx-version-min=%,$(CFLAGS)) -I tests
UNIT_TESTS    = $(patsubst tests/unit/%.m,$(TEST_DIR)/unit_%.app,$(wildcard tests/unit/*_test.m))
FEATURE_TESTS = $(patsubst tests/features/%.m,$(TEST_DIR)/feature_%.app,$(wildcard tests/features/*_test.m))
UI_CHECK      = $(TEST_DIR)/ui_check.app

$(TEST_OBJLIST): $(TEST_OBJS)
	@mkdir -p $(@D)
	@printf '%s\n' $(TEST_OBJS) > $@

# test_bundle: build the test bundle $(1) from the test source $(2).
define test_bundle
	@rm -rf $(1) && mkdir -p $(1)/Contents/MacOS
	$(CC) $(TEST_CFLAGS) $(LDFLAGS) -o $(1)/Contents/MacOS/$(basename $(notdir $(1))) $(2) -filelist $(TEST_OBJLIST)
	@ln -s $(CURDIR)/$(RSRC) $(1)/Contents/Resources
	@cp $(CONTENTS)/Info.plist $(1)/Contents/Info.plist
	@plutil -replace CFBundleExecutable -string $(basename $(notdir $(1))) $(1)/Contents/Info.plist
	@plutil -replace CFBundleIdentifier -string io.camb.hermit.vault.test.$(subst _,-,$(basename $(notdir $(1)))) \
	    $(1)/Contents/Info.plist
	@for key in CFBundleDocumentTypes UTExportedTypeDeclarations UTImportedTypeDeclarations; do \
	    plutil -remove $$key $(1)/Contents/Info.plist 2>/dev/null; done; true
endef

$(TEST_DIR)/unit_%.app: tests/unit/%.m tests/check.h $(TEST_OBJLIST) $(BUNDLE)
	$(call test_bundle,$@,$<)

$(TEST_DIR)/feature_%.app: tests/features/%.m tests/check.h $(TEST_OBJLIST) $(BUNDLE)
	$(call test_bundle,$@,$<)

$(UI_CHECK): tests/ui/ui_check.m tests/check.h $(TEST_OBJLIST) $(BUNDLE)
	$(call test_bundle,$@,$<)

# run_tests: run every test bundle in $(1), each with a fresh scratch
# folder (also its HOME) and the sample databases' folder, passing $(2);
# all run, and the target fails if any did. One that hangs (a modal
# alert, a deadlock) is killed after TEST_TIMEOUT seconds and fails.
TEST_RUN     = $(CURDIR)/$(TEST_DIR)/run
TEST_TIMEOUT = 120
# Each test empties its preference domain (tests/check.h); cfprefsd still
# leaves an empty file per domain here, removed after the run.
TEST_PREFS   = $(HOME)/Library/Preferences

define run_tests
	@failed=""; for t in $(1); do \
	    name=$$(basename $$t .app); echo "== $$name"; \
	    rm -rf "$(TEST_RUN)/$$name" && mkdir -p "$(TEST_RUN)/$$name/home" && \
	    HOME="$(TEST_RUN)/$$name/home" CFFIXED_USER_HOME="$(TEST_RUN)/$$name/home" \
	    HERMIT_SHARED_DB="$(TEST_RUN)/$$name/shared_data.db" \
	    VAULT_TEST_SCRATCH="$(TEST_RUN)/$$name" VAULT_TEST_DATA="$(CURDIR)/tests/data" \
	    perl -e 'alarm shift; exec @ARGV' $(TEST_TIMEOUT) $$t/Contents/MacOS/$$name $(2) \
	        || failed="$$failed $$name"; \
	done; \
	rm -f "$(TEST_PREFS)"/io.camb.hermit.vault.test.*.plist; \
	if [ -n "$$failed" ]; then echo "failed:$$failed"; exit 1; fi
endef

# test-unit: models and helpers (tests/unit), MacPass's own suite among them.
test-unit: $(UNIT_TESTS)
	$(call run_tests,$(UNIT_TESTS))
	@echo "test-unit: ok"

# test-features: each user-visible feature driven through Vault's own code
# on scratch copies of the sample databases in tests/data.
test-features: $(FEATURE_TESTS)
	$(call run_tests,$(FEATURE_TESTS))
	@echo "test-features: ok"

# test-ui: tests/ui/ui_check.m builds the real windows in this process,
# checks their chrome and layout and that they are released, and writes
# light and dark PNG snapshots to build/ui. In-process, so it needs no
# Screen Recording or Accessibility grant.
UI_SNAPSHOTS = build/ui

test-ui: $(UI_CHECK)
	@rm -rf $(UI_SNAPSHOTS) && mkdir -p $(UI_SNAPSHOTS)
	$(call run_tests,$(UI_CHECK),$(CURDIR)/$(UI_SNAPSHOTS))
	@echo "test-ui: ok"

clean:
	@rm -rf build $(BUNDLE)
