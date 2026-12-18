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
#   make plugin       build the MacPass plugin (build/hermit_browser.mpplugin)
#   make install-plugin  install it for MacPass (restart MacPass after)
#   make test-acid3   load http://acid3.acidtests.org/ in a WKWebView and
#                     report the score (needs the network)
#   make seed         (re)create the sandbox database with a few bookmarks
#                     and visits
#
# Requires the Xcode command-line tools, MacPorts sqlite3 + pkgconf, and
# lib/shared_data and lib/shared_ui in this repository.  See BUILD.md.
# =============================================================================

# The names of things live in src/identity.h and nowhere else: `ident` reads
# one #define out of it.
ident        = $(shell sed -n 's/^\#define $(1) *"\(.*\)"/\1/p' src/identity.h)
APP_NAME    := $(call ident,BROWSER_APP_NAME)
BUNDLE_NAME := $(call ident,BROWSER_BUNDLE_NAME)
BUNDLE_ID   := $(call ident,BROWSER_BUNDLE_ID)
BUILD_DATE_KEY := $(call ident,BROWSER_BUILD_DATE_KEY)
APP_ICON    := icons/$(call ident,BROWSER_APP_ICON)
ifeq ($(and $(APP_NAME),$(BUNDLE_NAME),$(BUNDLE_ID),$(BUILD_DATE_KEY),$(notdir $(APP_ICON))),)
$(error src/identity.h does not define every name the Makefile reads)
endif

BUNDLE   = $(BUNDLE_NAME).app
CONTENTS = $(BUNDLE)/Contents
MACOS    = $(CONTENTS)/MacOS
RSRC     = $(CONTENTS)/Resources
APP_BIN  = $(MACOS)/$(BUNDLE_NAME)

CC       = clang

# The version shown in the About panel; edit VERSION to change it.
VERSION := $(strip $(shell cat VERSION))
ifeq ($(VERSION),)
$(error the VERSION file is missing or empty)
endif

# pkg-config: MacPorts installs it in /opt/local/bin, which is not on every
# shell's PATH.  SQLite is MacPorts' on purpose: Notes, Tasks and the
# database manager link the same build, so every process on the one file
# runs one SQLite (WAL, file format, locking).
PKGCONF    := $(shell command -v pkg-config 2>/dev/null || echo /opt/local/bin/pkg-config)
PKG_CFLAGS := $(shell $(PKGCONF) --cflags sqlite3)
PKG_LIBS   := $(shell $(PKGCONF) --libs sqlite3)
ifeq ($(PKG_LIBS),)
$(error sqlite3 not found by $(PKGCONF): sudo port install sqlite3 pkgconf)
endif

# The Hermit OS repository root (this app is apps/<app>/ within it).
HERMIT_ROOT ?= $(abspath $(CURDIR)/../..)

# ── The shared modules ───────────────────────────────────────────────────
# The database module (schema, location, connections, checks) is
# lib/shared_data's and is compiled in; the tool panel, the command
# table and the small AppKit helpers are lib/shared_ui's.
SHARED_DATA_DIR ?= $(HERMIT_ROOT)/lib/shared_data
SHARED_SRC       = $(SHARED_DATA_DIR)/src/shared_db.c
ifeq ($(wildcard $(SHARED_SRC)),)
$(error $(SHARED_SRC) not found: expected under lib/ in the Hermit OS repository, or set SHARED_DATA_DIR)
endif
SHARED_UI_DIR ?= $(HERMIT_ROOT)/lib/shared_ui
SHARED_UI_SRCS = $(SHARED_UI_DIR)/src/shared_ui.m $(SHARED_UI_DIR)/src/shared_tool_panel.m \
                 $(SHARED_UI_DIR)/src/shared_commands.m
ifneq ($(words $(wildcard $(SHARED_UI_SRCS))),$(words $(SHARED_UI_SRCS)))
$(error $(SHARED_UI_DIR)/src is missing sources: expected under lib/ in the Hermit OS repository, or set SHARED_UI_DIR)
endif

# Compiled for macOS 14; linked for the build machine's macOS because
# MacPorts builds its SQLite for the system it runs on (the linker warns
# otherwise).
MIN_MACOS   = 14.0
LINK_MACOS := $(shell sw_vers -productVersion | cut -d. -f1).0

# Code-signing identity (as in Files and Notes): the first "Apple
# Development" identity in the keychain, else ad hoc.  Override with
#   make CODESIGN_IDENTITY="…"   (list: security find-identity -v -p codesigning)
# Only goals that build the bundle look the identity up.
SIGNING_GOALS := $(if $(MAKECMDGOALS),$(filter-out clean clean-dev,$(MAKECMDGOALS)),all)
ifneq ($(SIGNING_GOALS),)
ifeq ($(origin CODESIGN_IDENTITY),undefined)
CODESIGN_IDENTITY := $(or $(shell security find-identity -v -p codesigning 2>/dev/null \
    | sed -n 's/.*"\(Apple Development: [^"]*\)".*/\1/p' | head -n 1),-)
endif
# build/codesign.id records the signing identity; a changed identity
# backdates the bundle, which forces a re-sign.
$(shell mkdir -p build && (echo '$(CODESIGN_IDENTITY)' | cmp -s - build/codesign.id \
    || { echo '$(CODESIGN_IDENTITY)' > build/codesign.id; \
         [ -d $(BUNDLE) ] && touch -t 200001010000 $(BUNDLE); true; }))
endif

# sign: codesign one thing, saying nothing unless it fails.
sign = codesign --force --sign "$(CODESIGN_IDENTITY)" $(1) 2>build/codesign.log \
       || { cat build/codesign.log >&2; exit 1; }

# -Werror=unguarded-availability: an API newer than the deployment target
# without an @available check is a build error.  -MMD -MP: header
# dependency files, so editing a header rebuilds its users.
# -Wno-unused-parameter, Objective-C only: AppKit's delegate and action
# signatures leave parameters unused.  The C core keeps the warning.
COMMON   = -O2 -Wall -Wextra -Werror=unguarded-availability \
           -mmacosx-version-min=$(MIN_MACOS) -I src -I $(SHARED_DATA_DIR)/src -I $(SHARED_UI_DIR)/src \
           -MMD -MP $(PKG_CFLAGS)
CFLAGS   = -std=c11 $(COMMON)
MFLAGS   = -fobjc-arc $(COMMON) -Wno-unused-parameter

LDFLAGS   = -mmacosx-version-min=$(LINK_MACOS)
CORE_LIBS = $(PKG_LIBS) -framework CoreFoundation
APP_LIBS  = $(CORE_LIBS) -framework Cocoa -framework WebKit -framework UniformTypeIdentifiers -framework Security -framework Network

# The core: no UI, shared by the app, the seed tool and the tests.
CORE_SRCS = src/browser_paths.c src/store.c src/url_input.c src/filter_list.c src/firefox_import.c src/downloads.c src/user_agent.c src/http.c
UI_M_SRCS = $(wildcard src/*.m)

CORE_OBJS = $(patsubst src/%.c,build/%.o,$(CORE_SRCS)) build/shared_db.o
UI_OBJS   = $(patsubst src/%.m,build/%.o,$(UI_M_SRCS)) \
            $(patsubst $(SHARED_UI_DIR)/src/%.m,build/%.o,$(SHARED_UI_SRCS))
APP_OBJS  = $(CORE_OBJS) $(filter-out build/main.o,$(UI_OBJS))
DEPS      = $(CORE_OBJS:.o=.d) $(UI_OBJS:.o=.d)

.PHONY: all run seed plugin install-plugin install install-skill clean clean-dev test test-build test-unit test-features test-ui test-acid3

all: $(BUNDLE)

# ── The icon ─────────────────────────────────────────────────────────────
# The artwork is $(APP_ICON), a globe on a transparent 1024 px square; sips
# renders every iconset size from it and iconutil packs them.  The PNG also
# ships in Resources: the Dock tile and the About panel load it by name.
ICON      = build/app_icon.icns
ICONSET   = build/app_icon.iconset

$(ICON): $(APP_ICON) | build
	@rm -rf $(ICONSET) && mkdir -p $(ICONSET)
	@for s in 16 32 128 256 512; do \
	    sips -z $$s $$s $< --out $(ICONSET)/icon_$${s}x$${s}.png >/dev/null; \
	    sips -z $$((s * 2)) $$((s * 2)) $< --out $(ICONSET)/icon_$${s}x$${s}@2x.png >/dev/null; \
	done
	@iconutil -c icns -o $@ $(ICONSET)

# Info.plist gets every name from src/identity.h, the version from VERSION
# and the time the bundle was assembled (UTC), shown in the About panel.
$(BUNDLE): $(APP_BIN) resources/Info.plist resources/help.html resources/new_tab.html VERSION src/identity.h $(APP_ICON) $(ICON)
	@rm -rf $(RSRC) && mkdir -p $(RSRC)
	@cp resources/Info.plist $(CONTENTS)/Info.plist
	@plutil -replace CFBundleName -string "$(APP_NAME)" $(CONTENTS)/Info.plist
	@plutil -replace CFBundleDisplayName -string "$(APP_NAME)" $(CONTENTS)/Info.plist
	@plutil -replace CFBundleIdentifier -string "$(BUNDLE_ID)" $(CONTENTS)/Info.plist
	@plutil -replace CFBundleExecutable -string "$(BUNDLE_NAME)" $(CONTENTS)/Info.plist
	@plutil -replace CFBundleIconFile -string "app_icon" $(CONTENTS)/Info.plist
	@plutil -replace CFBundleShortVersionString -string "$(VERSION)" $(CONTENTS)/Info.plist
	@plutil -replace CFBundleVersion -string "$(VERSION)" $(CONTENTS)/Info.plist
	@plutil -replace LSMinimumSystemVersion -string "$(LINK_MACOS)" $(CONTENTS)/Info.plist
	@plutil -replace $(BUILD_DATE_KEY) -string "$$(date -u +%Y-%m-%dT%H:%M:%SZ)" $(CONTENTS)/Info.plist
	@cp $(APP_ICON) resources/help.html resources/new_tab.html $(RSRC)/
	@cp -X $(ICON) $(RSRC)/
	@$(call sign,$(BUNDLE))
	@touch $(BUNDLE)  # codesign rewrites the binary; keep the bundle newer

# Linked without the linker's own ad-hoc signature: the bundle rule signs.
$(APP_BIN): $(CORE_OBJS) $(UI_OBJS)
	@mkdir -p $(MACOS)
	$(CC) $(LDFLAGS) -Wl,-no_adhoc_codesign -o $@ $^ $(APP_LIBS)

# Objects also depend on the Makefile so flag changes rebuild everything.
build/%.o: src/%.c Makefile | build
	$(CC) $(CFLAGS) -c -o $@ $<

build/%.o: src/%.m Makefile | build
	$(CC) $(MFLAGS) -c -o $@ $<

build/%.o: $(SHARED_UI_DIR)/src/%.m Makefile | build
	$(CC) $(MFLAGS) -c -o $@ $<

build/shared_db.o: $(SHARED_SRC) Makefile | build
	$(CC) $(CFLAGS) -c -o $@ $<

-include $(DEPS)

build:
	@mkdir -p build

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
build/seed: tools/seed.c $(CORE_OBJS) Makefile | build
	$(CC) $(CFLAGS) $(LDFLAGS) -o $@ $< $(CORE_OBJS) $(CORE_LIBS)

seed: build/seed
	@rm -rf "$(DEV_DATA)" && mkdir -p "$(DEV_DATA)"
	@$(SANDBOX_ENV) build/seed

# ── Install ─────────────────────────────────────────────────────────────────
# Per-user install: no sudo.  A running installed copy is asked to quit
# first (SIGTERM, an ordinary Quit: the database is closed) and reopened
# afterwards; killed if it has not exited after 5 s.
INSTALL_DIR   = $(HOME)/Applications
INSTALLED_BIN = $(INSTALL_DIR)/$(BUNDLE)/Contents/MacOS/$(BUNDLE_NAME)

# The Claude Code skill (skill/SKILL.md) teaches Claude the control socket
# (src/control.h); installed beside the app so every Claude Code session on
# this Mac knows how to drive Browser.  Remove the folder to uninstall it.
SKILL_DIR = $(HOME)/.claude/skills/hermit-browser

install-skill: skill/SKILL.md
	@mkdir -p "$(SKILL_DIR)" && cp skill/SKILL.md "$(SKILL_DIR)/SKILL.md" && echo "Installed the skill to $(SKILL_DIR)"

install: all install-skill
	@mkdir -p "$(INSTALL_DIR)"
	@running=0; \
	if pgrep -qxf "$(INSTALLED_BIN)"; then \
	    running=1; \
	    pkill -TERM -xf "$(INSTALLED_BIN)"; \
	    for i in 1 2 3 4 5 6 7 8 9 10; do \
	        pgrep -qxf "$(INSTALLED_BIN)" || break; sleep 0.5; \
	    done; \
	    pkill -KILL -xf "$(INSTALLED_BIN)" 2>/dev/null; \
	    echo "Stopped the running $(APP_NAME)"; \
	fi; \
	rm -rf "$(INSTALL_DIR)/$(BUNDLE)" && \
	cp -R $(BUNDLE) "$(INSTALL_DIR)/$(BUNDLE)" && \
	echo "Installed to $(INSTALL_DIR)/$(BUNDLE)" && \
	if [ $$running = 1 ]; then open "$(INSTALL_DIR)/$(BUNDLE)" && echo "Reopened $(APP_NAME)"; fi

# ── The MacPass plugin ───────────────────────────────────────────────────
# macpass_plugin/ runs inside MacPass and answers Browser (macpass_protocol.h).
# Its MacPass classes are looked up in the running app, so no MacPass is
# needed to build it.  It trusts only a Browser signed with its own
# certificate: build and install both with the same CODESIGN_IDENTITY.
# MacPass loads plugins missing from its online list only while
# LoadIncompatiblePlugins is set; install-plugin says how and changes no
# MacPass setting itself.
PLUGIN        = build/hermit_browser.mpplugin
PLUGIN_BIN    = $(PLUGIN)/Contents/MacOS/hermit_browser
MACPASS_DIR   = $(HOME)/Library/Application Support/MacPass

plugin: $(PLUGIN)

$(PLUGIN): macpass_plugin/hermit_browser_plugin.m macpass_plugin/macpass_api.h macpass_plugin/Info.plist src/macpass_protocol.h src/identity.h VERSION Makefile | build
	@rm -rf $@ && mkdir -p $(dir $(PLUGIN_BIN))
	$(CC) $(filter-out -MMD -MP,$(MFLAGS)) -bundle $(LDFLAGS) -Wl,-U,'_OBJC_CLASS_$$_MPPlugin' -Wl,-U,'_OBJC_METACLASS_$$_MPPlugin' \
	    -o $(PLUGIN_BIN) $< -framework Cocoa -framework Security
	@cp macpass_plugin/Info.plist $@/Contents/Info.plist
	@plutil -replace CFBundleShortVersionString -string "$(VERSION)" $@/Contents/Info.plist
	@plutil -replace CFBundleVersion -string "$(VERSION)" $@/Contents/Info.plist
	@$(call sign,$@)

install-plugin: plugin
	@mkdir -p "$(MACPASS_DIR)" && rm -rf "$(MACPASS_DIR)/$(notdir $(PLUGIN))" && cp -R $(PLUGIN) "$(MACPASS_DIR)/" && \
	echo "Installed to $(MACPASS_DIR)/$(notdir $(PLUGIN)); quit and reopen MacPass to load it."
	@[ "$$(defaults read com.hicknhacksoftware.MacPass LoadIncompatiblePlugins 2>/dev/null)" = 1 ] || \
	echo "MacPass must first be allowed to load plugins outside its own list: defaults write com.hicknhacksoftware.MacPass LoadIncompatiblePlugins -bool YES"

clean:
	@rm -rf build $(BUNDLE)

clean-dev:
	@rm -rf dev

# ── Release checks ───────────────────────────────────────────────────────
# Not dependencies of all/run/install: they run only when asked for (a
# release).  Every test gets a scratch folder of its own under dev/test,
# with HERMIT_SHARED_DB and BROWSER_DATA_DIR pointing inside it.
TEST_DATA = $(CURDIR)/dev/test

test: test-build test-unit test-features test-ui
	@echo "all release checks passed"

# test-build: a from-scratch build has zero warnings, and the bundle is
# sound (valid Info.plist, executable present, signature verifies).
BUILD_LOG = build/build.log

test-build:
	@$(MAKE) clean
	@mkdir -p build
	@$(MAKE) all > $(BUILD_LOG) 2>&1 || { cat $(BUILD_LOG); exit 1; }
	@! grep -q 'warning:' $(BUILD_LOG) || { grep 'warning:' $(BUILD_LOG); echo "test-build: warnings"; exit 1; }
	@plutil -lint $(CONTENTS)/Info.plist >/dev/null
	@test -x $(APP_BIN)
	@codesign --verify --strict $(BUNDLE)
	@echo "test-build: ok"

# Unit tests (tests/unit/*_test.c) link the core alone: no AppKit, no
# display.  Feature tests (tests/features/*_test.m) drive the store, the
# content blocker, the plugins and the control socket (through curl) through
# the app's own objects, every one but main.o.  The UI check (tests/ui/ui_check.m) does the same and runs
# from a bundle of its own that borrows the app's Resources, so the icon
# loads, and the app's design setting (UIDesignRequiresCompatibility, read
# from resources/Info.plist), so it lays out and draws as the app does.
UNIT_BINS    = $(patsubst tests/unit/%.c,build/unit_%,$(wildcard tests/unit/*_test.c))
FEATURE_BINS = $(patsubst tests/features/%.m,build/feature_%,$(wildcard tests/features/*_test.m))
UI_CHECK     = build/ui_check.app

build/unit_%: tests/unit/%.c tests/check.h $(CORE_OBJS) Makefile | build
	$(CC) $(CFLAGS) -I tests $(LDFLAGS) -o $@ $< $(CORE_OBJS) $(CORE_LIBS)

build/feature_%: tests/features/%.m tests/check.h $(APP_OBJS) Makefile | build
	$(CC) $(MFLAGS) -I tests $(LDFLAGS) -o $@ $< $(APP_OBJS) $(APP_LIBS)

# A native plugin for the plugin feature test, built as a plugin author
# would build one (src/plugin_api.h); the test is told where it is.
TEST_PLUGIN = build/libtest_plugin.dylib

$(TEST_PLUGIN): tests/features/test_plugin.c src/plugin_api.h Makefile | build
	$(CC) $(CFLAGS) $(LDFLAGS) -dynamiclib -o $@ $<

$(UI_CHECK): tests/ui/ui_check.m tests/check.h $(APP_OBJS) $(BUNDLE) Makefile | build
	@rm -rf $@ && mkdir -p $@/Contents/MacOS
	$(CC) $(MFLAGS) -I tests $(LDFLAGS) -o $@/Contents/MacOS/ui_check $< $(APP_OBJS) $(APP_LIBS)
	@ln -s $(CURDIR)/$(RSRC) $@/Contents/Resources
	@plutil -create xml1 $@/Contents/Info.plist
	@plutil -insert CFBundleExecutable -string ui_check $@/Contents/Info.plist
	@plutil -insert CFBundleIdentifier -string io.camb.hermit.browser.ui-check $@/Contents/Info.plist
	@plutil -insert UIDesignRequiresCompatibility -bool \
	    $$(plutil -extract UIDesignRequiresCompatibility raw resources/Info.plist) $@/Contents/Info.plist

# run_tests: run each test program in $(1) on a scratch folder of its own.
define run_tests
	@for t in $(1); do \
	    name=$$(basename $$t .app); echo "== $$t"; \
	    case $$t in *.app) run=$$t/Contents/MacOS/$$name ;; *) run=$$t ;; esac; \
	    rm -rf "$(TEST_DATA)/$$name" && mkdir -p "$(TEST_DATA)/$$name" && \
	    BROWSER_DATA_DIR="$(TEST_DATA)/$$name/browser" BROWSER_TEST_PLUGIN="$(CURDIR)/$(TEST_PLUGIN)" \
	    HERMIT_SHARED_DB="$(TEST_DATA)/$$name/shared_data.db" ./$$run $(2) || exit 1; \
	done
endef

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

# test-acid3: tools/acid3.m loads the Acid3 test in a WKWebView built as
# the app builds its own and prints the score and the page's own report.
# 100/100 passes, as does 97/100 with only the three tests every current
# engine fails because their specifications changed (see the tool).  Not
# part of `make test`: it needs the network and the test's site.
ACID3 = build/acid3

$(ACID3): tools/acid3.m Makefile | build
	$(CC) $(MFLAGS) $(LDFLAGS) -o $@ $< -framework Cocoa -framework WebKit

test-acid3: $(ACID3)
	@$(ACID3)
