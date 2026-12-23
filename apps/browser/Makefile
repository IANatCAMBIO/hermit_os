# =============================================================================
# Browser — Makefile
#
#   make              build Browser.app
#   make run          run it on a sandbox database and data folder under dev/
#   make install      install the bundle in ~/Applications (no sudo) and the
#                     Claude Code skill in ~/.claude/skills (install-skill)
#   make clean        remove build/ and the bundle (dev/ is kept)
#   make clean-dev    remove dev/ (the sandbox and test data)
#   make test         the release checks: test-build test-unit test-features
#                     test-ui (never part of all/run/install)
#   make test-acid3   load http://acid3.acidtests.org/ in a WKWebView and
#                     report the score (needs the network)
#   make seed         (re)create the sandbox database with a few bookmarks
#                     and visits
#
# Requires the Xcode command-line tools, MacPorts sqlite3 + pkgconf, and
# lib/shared_data and lib/shared_ui in this repository.  See docs/BUILD.md.
# =============================================================================

# Building, signing and installing are lib/make/app.mk's.  The names of
# things live in src/identity.h and nowhere else.
HERMIT_ROOT ?= $(abspath $(CURDIR)/../..)
IDENT       = BROWSER
# SQLite, MacPorts' build.
PKGS        = sqlite3
FRAMEWORKS  = Cocoa WebKit UniformTypeIdentifiers Security Network CoreFoundation
SHARED_UI   = shared_ui shared_menus shared_tool_panel shared_commands shared_settings
# How Browser asks Vault for sign-ins: lib/vault_fill's header, which Vault
# includes too.
VAULT_FILL_DIR ?= $(HERMIT_ROOT)/lib/vault_fill
DEFS        = -I $(VAULT_FILL_DIR)/src
# The hardened runtime, which Vault requires of it (docs/BUILD.md).
ENTITLEMENTS = resources/browser.entitlements
SIGN_FLAGS  = --options runtime --entitlements $(ENTITLEMENTS)
include $(HERMIT_ROOT)/lib/make/app.mk

# The core: no UI, shared by the app, the seed tool and the tests.
CORE_LIBS = $(PKG_LIBS) -framework CoreFoundation
CORE_OBJS = $(call objects,$(wildcard src/*.c)) build/shared_db.o build/shared_socket.o
UI_OBJS   = $(call objects,$(wildcard src/*.m)) $(SHARED_UI_OBJS)
APP_OBJS  = $(CORE_OBJS) $(filter-out build/main.o,$(UI_OBJS))

.PHONY: seed install-skill test-acid3

$(APP_BIN): $(CORE_OBJS) $(UI_OBJS)

# The Vault fill button's icon: Vault's own menu bar chest, from its folder,
# at three pixels a point for the button's 20 pt.
VAULT_ICON = build/vault_icon.png
$(VAULT_ICON): $(HERMIT_ROOT)/apps/vault/resources/menu_bar_icon.png $(MAKEFILES_USED) | build
	@sips -Z 60 $< --out $@ >/dev/null

# What the app loads by name.  The icon's PNG is for the Dock tile and the
# About panel, as src/identity.h names it.
LOADED = resources/$(call ident,BROWSER_APP_ICON) $(VAULT_ICON) resources/help.html resources/new_tab.html

$(BUNDLE): $(APP_BIN) $(BUNDLE_DEPS) src/identity.h $(ENTITLEMENTS) $(LOADED)
	$(begin_bundle)
	@cp $(LOADED) $(RSRC)/
	$(end_bundle)

# ── The sandbox ─────────────────────────────────────────────────────────────
# Every run and test from this tree sets HERMIT_SHARED_DB to a file under
# dev/ (gitignored) and BROWSER_DATA_DIR (src/browser_paths.h) to a folder
# beside it, so the per-user database in ~/Library/Application Support/Hermit OS
# and the per-user browser folder are never touched.  The app never creates
# the database (Hermit OS Database Manager owns the real one): the seed tool
# creates the sandbox's.
DEV_DATA = $(CURDIR)/dev/data
override DEV_SHARED_DB = $(DEV_DATA)/shared_data.db
SANDBOX_ENV = BROWSER_DATA_DIR="$(DEV_DATA)/browser" HERMIT_SHARED_DB="$(DEV_SHARED_DB)"

run: $(BUNDLE)
	@[ -f "$(DEV_SHARED_DB)" ] || $(MAKE) seed
	@echo "$(SANDBOX_ENV)"
	@$(SANDBOX_ENV) $(APP_BIN)

# The seed tool writes a small database through the store API.  `make seed`
# always starts from an empty sandbox.
build/seed: tools/seed.c $(CORE_OBJS) $(MAKEFILES_USED) | build
	$(CC) $(CFLAGS) $(LDFLAGS) -o $@ $< $(CORE_OBJS) $(CORE_LIBS)

seed: build/seed
	@rm -rf "$(DEV_DATA)" && mkdir -p "$(DEV_DATA)"
	@$(SANDBOX_ENV) build/seed

# The Claude Code skill (skill/SKILL.md) teaches Claude the control socket
# (src/control.h); installed beside the app so every Claude Code session on
# this Mac knows how to drive Browser.  Remove the folder to uninstall it.
SKILL_DIR = $(HOME)/.claude/skills/hermit-browser

install-skill: skill/SKILL.md
	@mkdir -p "$(SKILL_DIR)" && cp skill/SKILL.md "$(SKILL_DIR)/SKILL.md" && echo "Installed the skill to $(SKILL_DIR)"

install: install-skill

# ── Tests ────────────────────────────────────────────────────────────────
# Every test gets a scratch folder of its own under dev/test, with
# HERMIT_SHARED_DB and BROWSER_DATA_DIR pointing inside it.

# Unit tests (tests/unit/*_test.c) link the core alone: no AppKit, no
# display.  Feature tests (tests/features/*_test.m) drive the store, the
# content blocker, the plugins and the control socket (through curl) through
# the app's own objects, every one but main.o.  The UI check (tests/ui/ui_check.m) does the same and runs
# from a bundle of its own that borrows the app's Resources, so the icon
# loads, and the app's design setting (UIDesignRequiresCompatibility, read
# from resources/Info.plist), so it lays out and draws as the app does.
UNIT_BINS    = $(patsubst tests/unit/%.c,build/unit_%,$(wildcard tests/unit/*_test.c))
# The Acid3 test (test-acid3, below) needs the network: it is not one of them.
ACID3_SRC    = tests/features/acid3_test.m
FEATURE_BINS = $(patsubst tests/features/%.m,build/feature_%,$(filter-out $(ACID3_SRC),$(wildcard tests/features/*_test.m)))
UI_CHECK     = build/ui_check.app

build/unit_%: tests/unit/%.c $(CHECK_H) $(CORE_OBJS) $(MAKEFILES_USED) | build
	$(CC) $(CFLAGS) $(TEST_FLAGS) $(LDFLAGS) -o $@ $< $(CORE_OBJS) $(CORE_LIBS)

build/feature_%: tests/features/%.m $(CHECK_H) $(APP_OBJS) $(MAKEFILES_USED) | build
	$(CC) $(MFLAGS) $(TEST_FLAGS) $(LDFLAGS) -o $@ $< $(APP_OBJS) $(LDLIBS)

# A native plugin for the plugin feature test, built as a plugin author
# would build one (src/plugin_api.h); the test is told where it is.
TEST_PLUGIN = build/libtest_plugin.dylib

$(TEST_PLUGIN): tests/features/test_plugin.c src/plugin_api.h $(MAKEFILES_USED) | build
	$(CC) $(CFLAGS) $(LDFLAGS) -dynamiclib -o $@ $<

$(UI_CHECK): tests/ui/ui_check.m $(CHECK_H) $(APP_OBJS) $(BUNDLE) $(MAKEFILES_USED) | build
	@rm -rf $@ && mkdir -p $@/Contents/MacOS
	$(CC) $(MFLAGS) $(TEST_FLAGS) $(LDFLAGS) -o $@/Contents/MacOS/ui_check $< $(APP_OBJS) $(LDLIBS)
	@ln -s $(CURDIR)/$(RSRC) $@/Contents/Resources
	@plutil -create xml1 $@/Contents/Info.plist
	@plutil -insert CFBundleExecutable -string ui_check $@/Contents/Info.plist
	@plutil -insert CFBundleIdentifier -string io.camb.hermit.browser.ui-check $@/Contents/Info.plist
	@plutil -insert UIDesignRequiresCompatibility -bool \
	    $$(plutil -extract UIDesignRequiresCompatibility raw resources/Info.plist) $@/Contents/Info.plist

TEST_ENV = BROWSER_DATA_DIR="$(TEST_HOME)/browser" BROWSER_TEST_PLUGIN="$(CURDIR)/$(TEST_PLUGIN)"

test-unit: $(UNIT_BINS)
	$(call run_tests,$(UNIT_BINS))
	@echo "test-unit: ok"

test-features: $(FEATURE_BINS) $(TEST_PLUGIN)
	$(call run_tests,$(FEATURE_BINS))
	@echo "test-features: ok"

# test-ui: the windows built in-process on a scratch database, their chrome
# checked, light and dark PNG snapshots written to dev/snapshots.
test-ui: $(UI_CHECK)
	@rm -rf dev/snapshots && mkdir -p dev/snapshots
	$(call run_tests,$(UI_CHECK),$(CURDIR)/dev/snapshots)
	@echo "test-ui: ok"

# test-acid3: tests/features/acid3_test.m loads the Acid3 test in a
# WKWebView built as the app builds its own and prints the score and the
# page's own report.  100/100 passes, as does 97/100 with only the three
# tests every current engine fails because their specifications changed
# (see the test).  Not part of `make test` (FEATURE_BINS leaves it out): it
# needs the network and the test's site.
ACID3 = build/acid3

$(ACID3): $(ACID3_SRC) $(APP_OBJS) $(MAKEFILES_USED) | build
	$(CC) $(MFLAGS) $(LDFLAGS) -o $@ $< $(APP_OBJS) $(LDLIBS)

test-acid3: $(ACID3)
	@$(ACID3)
