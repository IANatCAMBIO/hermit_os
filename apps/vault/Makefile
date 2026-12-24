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

# Building, signing and installing are lib/make/app.mk's.
HERMIT_ROOT ?= $(abspath $(CURDIR)/../..)
IDENT          = VAULT
FRAMEWORKS     = Cocoa Carbon Quartz Security CoreImage UniformTypeIdentifiers \
                 UserNotifications ScreenCaptureKit
SHARED_UI      = shared_ui shared_menus shared_tool_panel shared_settings
SIGN_FLAGS     = --options runtime --entitlements resources/vault.entitlements
# What Vault proves about its database (src/contents_proof.m) goes into the
# shared database, for Hermit OS Database Manager, through lib/vault_proof,
# one header, and lib/shared_data.  SQLite is MacPorts', the build every
# process on that file must run.
PKGS           = sqlite3
OWN_TEST_BUILD = 1
AFTER_INSTALL  = $(register_installed)
include $(HERMIT_ROOT)/lib/make/app.mk

# SQLite is linked in whole, so that opening the passwords never depends on
# MacPorts being there.
SQLITE_LIB := $(wildcard $(shell $(PKGCONF) --variable=libdir sqlite3)/libsqlite3.a)
ifeq ($(SQLITE_LIB),)
$(error libsqlite3.a not found: sudo port install sqlite3; with Homebrew, see the Hermit OS README.md, Prerequisites)
endif
PKG_LIBS := $(SQLITE_LIB) -lz -lxml2

# ── Sources ───────────────────────────────────────────────────────────────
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

# Browser fills sign-ins from Vault (src/browser_fill.m) over the protocol
# in lib/vault_fill, one header. Vault answers only Browser, named by the
# bundle identifier Browser's own identity.h spells, read from there so it
# is written once.
VAULT_FILL_DIR   ?= $(HERMIT_ROOT)/lib/vault_fill
VAULT_PROOF_DIR  ?= $(HERMIT_ROOT)/lib/vault_proof
BROWSER_IDENTITY ?= $(HERMIT_ROOT)/apps/browser/src/identity.h
BROWSER_FILL_CLIENT_ID := $(shell sed -n 's/^\#define BROWSER_BUNDLE_ID *"\(.*\)"/\1/p' $(BROWSER_IDENTITY) 2>/dev/null)
ifeq ($(BROWSER_FILL_CLIENT_ID),)
$(error $(BROWSER_IDENTITY) does not define BROWSER_BUNDLE_ID: expected apps/browser in the Hermit OS repository, or set BROWSER_IDENTITY)
endif

# A new database is offered to Hermit OS Database Manager
# (src/manager_offer.m), named the same way.
MANAGER_IDENTITY ?= $(HERMIT_ROOT)/apps/hermit_db/src/identity.h
MANAGER_BUNDLE_ID := $(shell sed -n 's/^\#define CDB_BUNDLE_ID *"\(.*\)"/\1/p' $(MANAGER_IDENTITY) 2>/dev/null)
ifeq ($(MANAGER_BUNDLE_ID),)
$(error $(MANAGER_IDENTITY) does not define CDB_BUNDLE_ID: expected apps/hermit_db in the Hermit OS repository, or set MANAGER_IDENTITY)
endif

# Vendored objects mirror their source path under build/vendor, so two files
# of the same name in different libraries cannot collide.
VENDOR_OBJS = $(patsubst %,build/%.o,$(basename $(VENDOR_SRCS)))
APP_OBJS    = $(call objects,$(wildcard src/*.m)) $(SHARED_UI_OBJS) build/shared_db.o build/shared_socket.o
OBJS        = $(VENDOR_OBJS) $(APP_OBJS)

INCLUDE_LIBS = KeePassKit KissXML TransformerKit HNHUi DDHotKey
HEADERS_STAMP = build/include/.stamp

# Where each library's headers are gathered from.
headers_KeePassKit     = $(KEEPASSKIT_DIRS)
headers_KissXML        = vendor/kissxml/KissXML
headers_TransformerKit = vendor/transformerkit/Sources
headers_HNHUi          = vendor/hnhui/HNHUi
headers_DDHotKey       = vendor/ddhotkey

# ── Flags ─────────────────────────────────────────────────────────────────
# -fmodules: KeePassKit's headers use @import.  MacPass and DDHotKey were
# written against Xcode prefix headers that imported Cocoa into every file,
# and many of their files rely on it, so every Objective-C file gets Cocoa
# the same way.
LIBXML2_INCLUDE := $(shell xcrun --show-sdk-path)/usr/include/libxml2
LIB_FLAGS   = -fmodules -I build/include $(addprefix -I build/include/,$(INCLUDE_LIBS)) \
              -I $(LIBXML2_INCLUDE)
OBJC_PREFIX = -include Cocoa/Cocoa.h
MFLAGS     += $(LIB_FLAGS) $(OBJC_PREFIX) -I $(VAULT_FILL_DIR)/src -I $(VAULT_PROOF_DIR)/src \
              -DBROWSER_FILL_CLIENT_ID='"$(BROWSER_FILL_CLIENT_ID)"' \
              -DMANAGER_BUNDLE_ID='"$(MANAGER_BUNDLE_ID)"'

# Vendored code is upstream's, kept as it was published so it can be
# compared and updated, so its warnings are upstream's to fix, not Vault's.
# It is built with -Wall less the kinds it raises, each one checked:
#   deprecated-declarations  upstream targets macOS 10.13, where they are not
#   incomplete-implementation  KPKSynchronizationChangesItem declares three
#                            constructors it never defines; nothing calls them
#   unused-but-set-variable, unused-property-ivar, unknown-pragmas,
#   nonportable-include-path, gnu-folding-constant  harmless leftovers
VENDOR_CFLAGS = -fobjc-arc -O2 -mmacosx-version-min=$(MIN_MACOS) -MMD -MP \
                -Werror=unguarded-availability $(LIB_FLAGS) -Wall -Wno-deprecated-declarations \
                -Wno-incomplete-implementation -Wno-unused-but-set-variable \
                -Wno-unused-property-ivar -Wno-unknown-pragmas \
                -Wno-nonportable-include-path -Wno-gnu-folding-constant

# ── Bundle ────────────────────────────────────────────────────────────────
# Bundle resources: the localizations, the KeePass entry icons (loaded by
# name, so copied flat into Resources) and the menu bar's
# chest (the app icon's artwork cropped to its edges, as the menu bar item
# shows it larger than the icon's margin would allow). $(KEY_ICON), the
# key, is the icon of .keyx files (Info.plist names it).
# KeePassKit's Localizable.strings become their own table,
# KeePassKit.strings, so they do not replace Vault's.
KEY_ICON = build/key_file_icon.icns
LPROJ_DIRS = $(wildcard resources/*.lproj)
RESOURCE_FILES = $(shell find resources -type f -not -name '.DS_Store')

$(BUNDLE): $(APP_BIN) $(BUNDLE_DEPS) $(RESOURCE_FILES) $(KEY_ICON)
	$(begin_bundle)
	@cp -RX $(LPROJ_DIRS) resources/icons/*.pdf resources/menu_bar_icon.png $(KEY_ICON) $(RSRC)/
	@for d in vendor/keepasskit/KeePassKit/Localization/*.lproj; do \
	    mkdir -p $(RSRC)/$$(basename $$d) && \
	    cp -X $$d/Localizable.strings $(RSRC)/$$(basename $$d)/KeePassKit.strings; \
	done
	$(end_bundle)

$(APP_BIN): $(OBJS)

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

$(APP_OBJS): $(HEADERS_STAMP)

# The client's identifier is compiled into browser_fill.o.
build/browser_fill.o: $(BROWSER_IDENTITY)

build/vendor/%.o: vendor/%.m $(HEADERS_STAMP) Makefile
	@mkdir -p $(@D)
	$(CC) $(VENDOR_CFLAGS) $(OBJC_PREFIX) -c -o $@ $<

build/vendor/%.o: vendor/%.c $(HEADERS_STAMP) Makefile
	@mkdir -p $(@D)
	$(CC) $(VENDOR_CFLAGS) -c -o $@ $<

-include $(VENDOR_OBJS:.o=.d)

run: all
	@open $(BUNDLE)

# ── Installing ───────────────────────────────────────────────────────────
# Launch Services keeps every Vault bundle it has seen, all with the same
# bundle identifier, and may take the document types and their icons from
# any of them: an old copy in the build tree once kept MacPass's padlock on
# .kdbx files. So install registers the installed bundle and forgets the
# ones in the build tree, and test-build forgets its scratch bundle.
LSREGISTER = /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

register_installed = \
	$(LSREGISTER) -u "$(CURDIR)/$(BUNDLE)" "$(CURDIR)/$(SCRATCH_BUILD)/$(BUNDLE)" 2>/dev/null; \
	$(LSREGISTER) -f "$(INSTALL_DIR)/$(BUNDLE)"

# ── Release checks ───────────────────────────────────────────────────────
# Not dependencies of all/run/install: they run only when asked for (a
# release). `make test` runs all four; each is also a target of its own.
# Tests touch only scratch data under build/tests and a preference domain
# of their own, never the user's databases or Vault's settings (see
# tests/check.h). `make clean` removes all of it.
TEST_DIR = build/tests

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
	@test -x $(SCRATCH_BUILD)/$(APP_BIN)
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
# strings and the entry icons load as they do in Vault.
TEST_OBJS     = $(filter-out build/main.o,$(OBJS))
TEST_OBJLIST  = $(TEST_DIR)/objects.list
TEST_CFLAGS   = $(filter-out -MMD -MP -mmacosx-version-min=%,$(MFLAGS)) $(TEST_FLAGS)
UNIT_TESTS    = $(patsubst tests/unit/%.m,$(TEST_DIR)/unit_%.app,$(wildcard tests/unit/*_test.m))
FEATURE_TESTS = $(patsubst tests/features/%.m,$(TEST_DIR)/feature_%.app,$(wildcard tests/features/*_test.m))
UI_CHECK      = $(TEST_DIR)/ui_check.app

$(TEST_OBJLIST): $(TEST_OBJS)
	@mkdir -p $(@D)
	@printf '%s\n' $(TEST_OBJS) > $@

# test_bundle: build the test bundle $(1) from the test source $(2).
define test_bundle
	@rm -rf $(1) && mkdir -p $(1)/Contents/MacOS
	$(CC) $(TEST_CFLAGS) $(LDFLAGS) -o $(1)/Contents/MacOS/$(basename $(notdir $(1))) $(2) -filelist $(TEST_OBJLIST) $(LDLIBS)
	@ln -s $(CURDIR)/$(RSRC) $(1)/Contents/Resources
	@cp $(CONTENTS)/Info.plist $(1)/Contents/Info.plist
	@plutil -replace CFBundleExecutable -string $(basename $(notdir $(1))) $(1)/Contents/Info.plist
	@plutil -replace CFBundleIdentifier -string io.camb.hermit.vault.test.$(subst _,-,$(basename $(notdir $(1)))) \
	    $(1)/Contents/Info.plist
	@for key in CFBundleDocumentTypes UTExportedTypeDeclarations UTImportedTypeDeclarations; do \
	    plutil -remove $$key $(1)/Contents/Info.plist 2>/dev/null; done; true
endef

$(TEST_DIR)/unit_%.app: tests/unit/%.m $(CHECK_H) $(TEST_OBJLIST) $(BUNDLE)
	$(call test_bundle,$@,$<)

$(TEST_DIR)/feature_%.app: tests/features/%.m $(CHECK_H) $(TEST_OBJLIST) $(BUNDLE)
	$(call test_bundle,$@,$<)

$(UI_CHECK): tests/ui/ui_check.m $(CHECK_H) $(TEST_OBJLIST) $(BUNDLE)
	$(call test_bundle,$@,$<)

# run_test_bundles: run every test bundle in $(1), each with a fresh scratch
# folder (also its HOME) and the sample databases' folder, passing $(2);
# all run, and the target fails if any did. One that hangs (a modal
# alert, a deadlock) is killed after TEST_TIMEOUT seconds and fails.
TEST_RUN     = $(CURDIR)/$(TEST_DIR)/run
TEST_TIMEOUT = 120
# Each test empties its preference domain (tests/check.h); cfprefsd still
# leaves an empty file per domain here, removed after the run.
TEST_PREFS   = $(HOME)/Library/Preferences

define run_test_bundles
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
	$(call run_test_bundles,$(UNIT_TESTS))
	@echo "test-unit: ok"

# test-features: each user-visible feature driven through Vault's own code
# on scratch copies of the sample databases in tests/data.
test-features: $(FEATURE_TESTS)
	$(call run_test_bundles,$(FEATURE_TESTS))
	@echo "test-features: ok"

# test-ui: tests/ui/ui_check.m builds the real windows in this process,
# checks their chrome and layout and that they are released, and writes
# light and dark PNG snapshots to build/ui. In-process, so it needs no
# Screen Recording or Accessibility grant.
UI_SNAPSHOTS = build/ui

test-ui: $(UI_CHECK)
	@rm -rf $(UI_SNAPSHOTS) && mkdir -p $(UI_SNAPSHOTS)
	$(call run_test_bundles,$(UI_CHECK),$(CURDIR)/$(UI_SNAPSHOTS))
	@echo "test-ui: ok"

