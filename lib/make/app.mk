# =============================================================================
# app.mk — what every Hermit OS app's Makefile has in common: the bundle's
# layout and names, the version, code signing, compiler flags, compiling
# the sources and the shared libraries, installing, and the build check.
# An app's own Makefile names the app, lists what it is made of, and has
# the rules that are its alone.
#
#   HERMIT_ROOT ?= $(abspath $(CURDIR)/../..)
#   APP_NAME    = Files                       (or IDENT = FILES, below)
#   FRAMEWORKS  = Cocoa Quartz
#   include $(HERMIT_ROOT)/lib/make/app.mk
#
#   OBJS = $(call objects,$(wildcard src/*.m)) $(SHARED_UI_OBJS)
#   $(APP_BIN): $(OBJS)
#   $(BUNDLE): $(APP_BIN) $(BUNDLE_DEPS) $(IMAGES)
#   	$(begin_bundle)
#   	@cp $(IMAGES) $(RSRC)/
#   	$(end_bundle)
#
# Set before the include:
#   APP_NAME        the name people see
#   BUNDLE_NAME     the bundle's and the executable's   (default APP_NAME)
#   BUNDLE_ID       when resources/Info.plist leaves it out
#   IDENT           instead of the three above: the prefix of the names in
#                   src/identity.h (<IDENT>_APP_NAME, _BUNDLE_NAME, _BUNDLE_ID)
#   FRAMEWORKS      the frameworks the app links
#   PKGS            MacPorts (or Homebrew) libraries, by pkg-config name
#   STATIC_SQLITE   1 to link SQLite in whole, so that the app opens without
#                   MacPorts there (PKGS = sqlite3 alone)
#   SHARED_UI       the lib/shared_ui modules it uses   (default all)
#   DEFS            more preprocessor flags
#   SIGN_AS         a certificate to prefer (go_fish's own); cert.mk makes one
#   SIGN_OWN_ONLY   1 when an Apple Development certificate will not do: ad hoc
#                   without SIGN_AS's
#   SIGN_FLAGS      more codesign flags (hardened runtime, entitlements)
#   OWN_TEST_BUILD  1 when the app has a test-build of its own
#   BUILD_CHECK     a shell command test-build runs on the finished bundle
#   BEFORE_INSTALL, AFTER_INSTALL
#                   shell commands `make install` runs once the running copy
#                   has stopped, and once the new one is in place
#
#   TEST_ENV        environment run_tests gives each test
#
# Goals: all build clean clean-dev install test test-build.  The app adds
# run and the tests it has.
# =============================================================================

.DEFAULT_GOAL := all
.PHONY: all run install clean clean-dev test test-build test-unit test-features test-ui

CC = clang

# Everything built depends on these, so a changed flag rebuilds it.
MAKEFILES_USED = Makefile VERSION $(HERMIT_ROOT)/lib/make/app.mk

# ── Names ────────────────────────────────────────────────────────────────
# ident: read one #define out of src/identity.h, where an app that has the
# file spells its names once for the code and the build.
ident = $(shell sed -n 's/^\#define $(1) *"\(.*\)"/\1/p' src/identity.h)
ifdef IDENT
APP_NAME       := $(call ident,$(IDENT)_APP_NAME)
BUNDLE_NAME    := $(call ident,$(IDENT)_BUNDLE_NAME)
BUNDLE_ID      := $(call ident,$(IDENT)_BUNDLE_ID)
ifeq ($(and $(APP_NAME),$(BUNDLE_NAME),$(BUNDLE_ID)),)
$(error src/identity.h does not define every name the build reads)
endif
endif
BUNDLE_NAME ?= $(APP_NAME)
# Building and installing replace the bundle of this name.
ifneq ($(words $(BUNDLE_NAME)),1)
$(error the bundle's name is "$(BUNDLE_NAME)": APP_NAME or BUNDLE_NAME must give one word)
endif

BUNDLE   = $(BUNDLE_NAME).app
CONTENTS = $(BUNDLE)/Contents
MACOS    = $(CONTENTS)/MacOS
RSRC     = $(CONTENTS)/Resources
PLIST    = $(CONTENTS)/Info.plist
APP_BIN  = $(MACOS)/$(BUNDLE_NAME)

# The version (CFBundleShortVersionString); edit VERSION to change it.
VERSION := $(strip $(shell cat VERSION))
ifeq ($(VERSION),)
$(error the VERSION file is missing or empty)
endif

# ── MacPorts libraries ───────────────────────────────────────────────────
# pkg-config is in /opt/local/bin, which is not on every shell's PATH.
# SQLite is MacPorts' on purpose: every program on the one shared database
# must run the same build of it (WAL, file format, locking).
#
# Sources are compiled for MIN_MACOS, so an API newer than that is a build
# error.  MacPorts builds its libraries for the system it runs on, and the
# linker warns about a program claiming to run on less, so an app that uses
# them is linked for this Mac's macOS.
MIN_MACOS  = 14.0
LINK_MACOS = $(MIN_MACOS)
ifdef PKGS
PKGCONF    := $(shell command -v pkg-config 2>/dev/null || echo /opt/local/bin/pkg-config)
PKG_CFLAGS := $(shell $(PKGCONF) --cflags $(PKGS))
PKG_LIBS   := $(shell $(PKGCONF) --libs $(PKGS))
LINK_MACOS := $(shell sw_vers -productVersion | cut -d. -f1).0
ifeq ($(PKG_LIBS),)
$(error $(PKGS) not found by $(PKGCONF): sudo port install pkgconf and the libraries (docs/BUILD.md); with Homebrew, see the Hermit OS README.md, Prerequisites)
endif
ifdef STATIC_SQLITE
SQLITE_LIB := $(wildcard $(shell $(PKGCONF) --variable=libdir sqlite3)/libsqlite3.a)
ifeq ($(SQLITE_LIB),)
$(error libsqlite3.a not found: sudo port install sqlite3; with Homebrew, see the Hermit OS README.md, Prerequisites)
endif
PKG_LIBS := $(SQLITE_LIB) -lz
endif
endif

# ── The shared libraries ─────────────────────────────────────────────────
# Compiled in from source: the interface pieces (lib/shared_ui) and the
# database module (lib/shared_data).
SHARED_UI_DIR   ?= $(HERMIT_ROOT)/lib/shared_ui
SHARED_DATA_DIR ?= $(HERMIT_ROOT)/lib/shared_data
SHARED_UI       ?= $(basename $(notdir $(wildcard $(SHARED_UI_DIR)/src/*.m)))
SHARED_UI_OBJS   = $(patsubst %,build/%.o,$(SHARED_UI))
SHARED_DATA_OBJS = $(patsubst $(SHARED_DATA_DIR)/src/%.c,build/%.o,$(wildcard $(SHARED_DATA_DIR)/src/*.c))
ifeq ($(and $(wildcard $(SHARED_UI_DIR)/src/shared_ui.m),$(wildcard $(SHARED_DATA_DIR)/src/shared_db.c)),)
$(error $(SHARED_UI_DIR) or $(SHARED_DATA_DIR) not found: expected under lib/ in the Hermit OS repository)
endif

# ── Flags ────────────────────────────────────────────────────────────────
# -Werror=unguarded-availability: an API newer than MIN_MACOS without an
# @available check is a build error.  (Clang cannot check messages to
# __kindof receivers such as NSApp.)
# -MMD -MP: header dependency files, so editing a header rebuilds its users.
# -Wno-unused-parameter, Objective-C only: AppKit's delegate, action and
# notification signatures leave parameters unused.
BASE_FLAGS = -O2 -Wall -Wextra -Werror=unguarded-availability \
             -mmacosx-version-min=$(MIN_MACOS) -MMD -MP \
             -I src -I $(SHARED_UI_DIR)/src -I $(SHARED_DATA_DIR)/src \
             $(DEFS) $(PKG_CFLAGS)
CFLAGS     = -std=c11 $(BASE_FLAGS)
MFLAGS     = -fobjc-arc $(BASE_FLAGS) -Wno-unused-parameter
# For test programs: the shared harness, the app's own part of it if it has
# one, and where a test finds both.
CHECK_H    = $(wildcard $(HERMIT_ROOT)/lib/test/*.h) $(wildcard tests/check.h)
TEST_FLAGS = -I $(HERMIT_ROOT)/lib/test -I tests
LDFLAGS    = -mmacosx-version-min=$(LINK_MACOS)
LDLIBS     = $(PKG_LIBS) $(addprefix -framework ,$(FRAMEWORKS))

# objects: the object files of the sources $(1).
objects = $(patsubst %,build/%.o,$(basename $(notdir $(1))))

# ── Code signing ─────────────────────────────────────────────────────────
# macOS ties privacy grants (Full Disk Access, Accessibility, ...) to the
# app's signature: for an ad-hoc ("-") signature that is the exact build, so
# every rebuild loses them; for a certificate it is the bundle ID plus the
# certificate, which rebuilds keep.  SIGN_AS if the keychain has it, else
# the first "Apple Development" identity, else ad hoc.  Override with
#   make CODESIGN_IDENTITY="…"   (list: security find-identity -v -p codesigning)
#
# Cleaning looks nothing up.
ifneq ($(if $(MAKECMDGOALS),$(filter-out clean clean-dev,$(MAKECMDGOALS)),all),)
ifeq ($(origin CODESIGN_IDENTITY),undefined)
first_identity = $(shell security find-identity -v -p codesigning 2>/dev/null \
    | sed -n 's/.*"\($(1)[^"]*\)".*/\1/p' | head -n 1)
CODESIGN_IDENTITY := $(or $(if $(SIGN_AS),$(call first_identity,$(SIGN_AS))),$(if $(SIGN_OWN_ONLY),,$(call first_identity,Apple Development: )),-)
endif

# build/codesign.id records the identity.  When it changes it is rewritten
# (while the Makefile is read) and the bundle is backdated, which forces a
# re-sign; an unchanged identity triggers nothing.
$(shell mkdir -p build && (echo '$(CODESIGN_IDENTITY)' | cmp -s - build/codesign.id \
    || { echo '$(CODESIGN_IDENTITY)' > build/codesign.id; \
         [ -d $(BUNDLE) ] && touch -t 200001010000 $(BUNDLE); true; }))
endif

# ── Building ─────────────────────────────────────────────────────────────
all: $(BUNDLE)

include $(HERMIT_ROOT)/lib/make/app_icon.mk

build:
	@mkdir -p build

build/%.o: src/%.c $(MAKEFILES_USED) | build
	$(CC) $(CFLAGS) -c -o $@ $<

build/%.o: src/%.m $(MAKEFILES_USED) | build
	$(CC) $(MFLAGS) -c -o $@ $<

build/%.o: $(SHARED_UI_DIR)/src/%.m $(MAKEFILES_USED) | build
	$(CC) $(MFLAGS) -c -o $@ $<

build/%.o: $(SHARED_DATA_DIR)/src/%.c $(MAKEFILES_USED) | build
	$(CC) $(CFLAGS) -c -o $@ $<

-include $(wildcard build/*.d)

# Linked without the linker's own ad-hoc signature: end_bundle signs, and
# codesign would otherwise report replacing it on every build.
$(APP_BIN):
	@mkdir -p $(MACOS)
	$(CC) $(LDFLAGS) -Wl,-no_adhoc_codesign -o $@ $^ $(LDLIBS)

# begin_bundle: a fresh Resources (so removed files do not linger) with the
# icon, and Info.plist with the names, the version and the build time (UTC,
# for the About panel) filled in.  The app's rule then copies its own resources and ends with
# end_bundle, which signs; codesign rewrites the executable, so the bundle
# is touched to stay newer than it.
BUNDLE_DEPS = resources/Info.plist $(ICON) $(MAKEFILES_USED)
define begin_bundle
	@rm -rf $(RSRC) && mkdir -p $(RSRC)
	@cp resources/Info.plist $(PLIST)
	@set -e; stamp() { plutil -replace "$$1" -string "$$2" $(PLIST); }; \
	stamp CFBundleName "$(APP_NAME)"; \
	stamp CFBundleDisplayName "$(APP_NAME)"; \
	stamp CFBundleExecutable "$(BUNDLE_NAME)"; \
	stamp CFBundleIconFile "$(basename $(notdir $(ICON)))"; \
	stamp CFBundleShortVersionString "$(VERSION)"; \
	stamp CFBundleVersion "$(VERSION)"; \
	stamp LSMinimumSystemVersion "$(LINK_MACOS)"; \
	stamp HermitBuildDate "$$(date -u +%Y-%m-%dT%H:%M:%SZ)"; \
	$(if $(BUNDLE_ID),stamp CFBundleIdentifier "$(BUNDLE_ID)";)
	@cp -X $(ICON) $(RSRC)/
endef
define end_bundle
	@codesign --force $(SIGN_FLAGS) --sign "$(CODESIGN_IDENTITY)" $(BUNDLE) 2>build/codesign.log \
	    || { cat build/codesign.log >&2; exit 1; }
	@touch $(BUNDLE)
endef

# ── Installing ───────────────────────────────────────────────────────────
# Per user, no sudo.  A running installed copy is asked to quit (SIGTERM),
# killed if it has not within 5 s, and reopened afterwards, so the new build
# is what runs.  The old bundle is removed first because cp -R into it would
# nest the new one inside.  Opening is tried again: Launch Services can
# still be holding the copy that just quit.
#
# The new bundle is registered with Launch Services again: macOS keeps icons
# by bundle identifier, and went on showing an app's old one in notifications
# after the icon had changed.
LSREGISTER = /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
INSTALL_DIR   ?= $(HOME)/Applications
INSTALLED_BIN  = $(INSTALL_DIR)/$(APP_BIN)
BEFORE_INSTALL ?= true
AFTER_INSTALL  ?= true

install: all
	@mkdir -p "$(INSTALL_DIR)"
	@running() { pgrep -qxf "$(INSTALLED_BIN)"; }; \
	was_running=0; \
	if running; then \
	    was_running=1; \
	    pkill -TERM -xf "$(INSTALLED_BIN)"; \
	    for i in 1 2 3 4 5 6 7 8 9 10; do running || break; sleep 0.5; done; \
	    pkill -KILL -xf "$(INSTALLED_BIN)" 2>/dev/null; \
	    echo "Stopped the running $(APP_NAME)"; \
	fi; \
	{ $(BEFORE_INSTALL); } && \
	rm -rf "$(INSTALL_DIR)/$(BUNDLE)" && \
	cp -R $(BUNDLE) "$(INSTALL_DIR)/$(BUNDLE)" && \
	$(LSREGISTER) -f "$(INSTALL_DIR)/$(BUNDLE)" && \
	{ $(AFTER_INSTALL); } && \
	echo "Installed to $(INSTALL_DIR)/$(BUNDLE)" || exit 1; \
	[ $$was_running = 1 ] || exit 0; \
	for try in 1 2 3; do \
	    open "$(INSTALL_DIR)/$(BUNDLE)" >/dev/null 2>&1; \
	    for i in 1 2 3 4 5 6; do \
	        running && { echo "Reopened $(APP_NAME)"; exit 0; }; sleep 0.5; \
	    done; \
	done; \
	echo "$(APP_NAME) is installed but did not reopen; open it yourself"

clean:
	@rm -rf build $(BUNDLE)

# dev/ is the sandbox some apps run and test on; gitignored.
clean-dev:
	@rm -rf dev

# ── Release checks ───────────────────────────────────────────────────────
# Never part of all, run or install: `make test` runs the four when a
# release is being cut, and each is a goal of its own.
test: test-build test-unit test-features test-ui
	@echo "all release checks passed"

# run_tests: run each test program or test bundle in $(1), with the
# arguments $(2), on a scratch folder of its own under dev/test.  The shared
# database is a file in it, and TEST_ENV, which can name the folder as
# $(TEST_HOME), points the app's own data there.
TEST_DATA = $(CURDIR)/dev/test
TEST_HOME = $(TEST_DATA)/$$name
define run_tests
	@for t in $(1); do \
	    name=$$(basename $$t .app); echo "== $$t"; \
	    case $$t in *.app) run=$$t/Contents/MacOS/$$name ;; *) run=$$t ;; esac; \
	    rm -rf "$(TEST_DATA)/$$name" && mkdir -p "$(TEST_HOME)" && \
	    $(TEST_ENV) HERMIT_SHARED_DB="$(TEST_HOME)/shared_data.db" ./$$run $(2) || exit 1; \
	done
endef

# test-build: a from-scratch build has no warnings, and the bundle is sound
# (valid Info.plist, executable present, signature verifies).
ifndef OWN_TEST_BUILD
BUILD_LOG    = build/build.log
BUILD_CHECK ?= true

test-build:
	@$(MAKE) clean
	@mkdir -p build
	@$(MAKE) all > $(BUILD_LOG) 2>&1 || { cat $(BUILD_LOG); exit 1; }
	@! grep 'warning:' $(BUILD_LOG) || { echo "test-build: warnings"; exit 1; }
	@plutil -lint $(PLIST) >/dev/null
	@test -x $(APP_BIN)
	@codesign --verify --strict $(BUNDLE)
	@$(BUILD_CHECK)
	@echo "test-build: ok"
endif
