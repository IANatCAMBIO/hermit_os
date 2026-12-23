# Tasks — Makefile.  See docs/BUILD.md for the full reference.
#
#   make          build the app bundle
#   make run      launch it against the sandbox data in dev/data
#   make seed     (re)create the sandbox test database through the core API
#   make test     the release checks: test-build test-unit test-features test-ui
#                 (test-unit: the core tests, no AppKit, no display)
#   make ui-check build the windows in-process: snapshots, ownership, memory
#   make install  copy the bundle to ~/Applications
#   make clean    remove build/ and the bundle

# Building, signing and installing are lib/make/app.mk's.

# ── Identity ─────────────────────────────────────────────────────────────
# The ONE place the app's names are defined.  They reach the code as the
# TASKS_* macros below and reach Info.plist through plutil; nothing else
# spells them.
APP_NAME      = Tasks
BUNDLE_ID     = io.camb.hermit.tasks
# Folder under ~/Library/Application Support holding the database, the ini
# and the attachments.  Renaming it moves none of them: move the folder by
# hand when it changes.
DATA_DIR_NAME = Hermit OS/tasks
BUILD_DATE_KEY = TasksBuildDate

# GLib (core utilities) and SQLite, both from MacPorts.
PKGS       = glib-2.0 sqlite3
FRAMEWORKS = Cocoa Carbon UniformTypeIdentifiers UserNotifications EventKit CoreFoundation
DEFS       = -DTASKS_APP_NAME='"$(APP_NAME)"' \
             -DTASKS_BUNDLE_ID='"$(BUNDLE_ID)"' \
             -DTASKS_DATA_DIR_NAME='"$(DATA_DIR_NAME)"' \
             -DTASKS_APP_ICON='"$(notdir $(ICON))"'
# The ini moved into the Hermit OS folder.
BEFORE_INSTALL = sh "$(HERMIT_ROOT)/tools/migrate/one_folder.sh" Tasks

HERMIT_ROOT ?= $(abspath $(CURDIR)/../..)
include $(HERMIT_ROOT)/lib/make/app.mk

# ── Sandbox data ─────────────────────────────────────────────────────────
# `make run`, `make seed`, `make test` and `make ui-check` ALWAYS point the
# app at these directories through TASKS_DATA_DIR (src/task_paths.h) — the
# ini and attachments — and at a shared database
# file inside them through HERMIT_SHARED_DB (shared_db.h), so no
# development run ever uses the per-user data directory or the per-user
# shared database.  dev/ is gitignored.
# `override`: these feed `rm -rf` below, so a value given on the command
# line or in the environment must not be able to replace them.
override DEV_DATA      = $(CURDIR)/dev/data
override TEST_DATA     = $(CURDIR)/dev/test-data
override DEV_SHARED_DB = $(DEV_DATA)/shared_data.db
# The environment of every development run: both variables, always.
SANDBOX_ENV = TASKS_DATA_DIR="$(DEV_DATA)" HERMIT_SHARED_DB="$(DEV_SHARED_DB)"

# ── Objects ──────────────────────────────────────────────────────────────
# Every src/*.c is the toolkit-free core; every src/*.m is the AppKit
# layer.  A .c and a .m must not share a base name (both would build to
# the same object).  The shared database module joins the core, and so
# does shared_ui's saved-order helper (plain C in a .m: task_order.c and
# its test use it).
CORE_OBJS = $(call objects,$(wildcard src/*.c)) $(SHARED_DATA_OBJS) build/shared_order.o
UI_OBJS   = $(call objects,$(wildcard src/*.m)) $(filter-out build/shared_order.o,$(SHARED_UI_OBJS))
OBJS      = $(CORE_OBJS) $(UI_OBJS)
# What the core links, for the tests and the seed tool: no AppKit.
CORE_LIBS = $(PKG_LIBS) -framework CoreFoundation

.PHONY: seed ui-check

# ── Bundle ───────────────────────────────────────────────────────────────
# HELP_PAGE is what Help > Tasks Help opens.  CHIME is the sound a reminder
# plays (src/task_notify.m loads it by this name).
HELP_PAGE  = resources/help.html
CHIME      = resources/chime.wav

$(APP_BIN): $(OBJS)

$(BUNDLE): $(APP_BIN) $(BUNDLE_DEPS) $(HELP_PAGE) $(CHIME)
	$(begin_bundle)
	@cp $(HELP_PAGE) $(CHIME) $(RSRC)/
	$(end_bundle)

# ── Sandbox run ──────────────────────────────────────────────────────────
# The binary is run directly (not through `open`) so that the sandbox
# variables reach it and its log output stays in this terminal.  The
# sandbox is seeded first if it has no database yet.
run: all
	@[ -f "$(DEV_SHARED_DB)" ] || $(MAKE) seed
	$(SANDBOX_ENV) $(APP_BIN)

# The seed tool writes a realistic test database through the core API.
# `make seed` always starts from an empty sandbox, so the result is the
# same every time.
build/seed: tools/seed.c $(CORE_OBJS) $(MAKEFILES_USED) | build
	$(CC) $(CFLAGS) -c -o build/seed.o $<
	$(CC) -o $@ build/seed.o $(LDFLAGS) $(CORE_OBJS) $(CORE_LIBS)

seed: build/seed
	@rm -rf "$(DEV_DATA)" && mkdir -p "$(DEV_DATA)"
	$(SANDBOX_ENV) build/seed

# ── Tests ────────────────────────────────────────────────────────────────
# tests/unit/*_test.c, each linked against the core objects only — no AppKit —
# and run with TASKS_DATA_DIR set to a scratch directory that is emptied
# first and HERMIT_SHARED_DB to a file inside it; every file a test
# creates is inside it (each test then points both at a scratch folder of
# its own, tests/check.h).  CoreFoundation (in CORE_LIBS) also serves the
# run loop the main-loop tests spin.
TEST_SRCS = $(wildcard tests/unit/*_test.c)
TEST_BINS = $(patsubst tests/unit/%.c,build/%,$(TEST_SRCS))

build/%_test: tests/unit/%_test.c $(CHECK_H) tests/fixture.h $(CORE_OBJS) $(MAKEFILES_USED) | build
	$(CC) $(CFLAGS) $(TEST_FLAGS) -c -o $@.o $<
	$(CC) -o $@ $@.o $(LDFLAGS) $(CORE_OBJS) $(CORE_LIBS)

test-unit: $(TEST_BINS)
	@rm -rf "$(TEST_DATA)" && mkdir -p "$(TEST_DATA)"
	@for t in $(TEST_BINS); do \
	    echo "== $$t"; TASKS_DATA_DIR="$(TEST_DATA)" \
	        HERMIT_SHARED_DB="$(TEST_DATA)/shared_data.db" ./$$t || exit 1; \
	done
	@echo "test-unit: ok"

# ── UI check ─────────────────────────────────────────────────────────────
# tests/ui/ui_check.m linked against every app object but main.o: it builds
# the real windows against the sandbox, writes PNG snapshots of them to
# dev/snapshots, and checks window ownership and memory from the inside
# (needs no Screen Recording, Accessibility or Developer Tools permission).
# It runs from a throwaway bundle under build/ so that the app icon is
# found the way the app finds it.  Not part of the app.
UI_CHECK_APP  = build/ui_check.app/Contents
UI_CHECK_BIN  = $(UI_CHECK_APP)/MacOS/ui_check
UI_CHECK_OBJS = $(filter-out build/main.o,$(OBJS))

$(UI_CHECK_BIN): tests/ui/ui_check.m $(CHECK_H) $(UI_CHECK_OBJS) $(ICON) $(MAKEFILES_USED) | build
	@rm -rf build/ui_check.app && mkdir -p $(UI_CHECK_APP)/MacOS $(UI_CHECK_APP)/Resources
	@cp $(ICON) $(UI_CHECK_APP)/Resources/
	$(CC) $(MFLAGS) $(TEST_FLAGS) -c -o build/ui_check.o $<
	$(CC) -o $@ build/ui_check.o $(UI_CHECK_OBJS) $(LDFLAGS) $(LDLIBS)

ui-check: $(UI_CHECK_BIN)
	@[ -f "$(DEV_SHARED_DB)" ] || $(MAKE) seed
	$(SANDBOX_ENV) $(UI_CHECK_BIN) "$(CURDIR)/dev/snapshots"

# test-features: each user-visible feature driven through the app's own
# code on seeded scratch data (tests/features/). None written yet.
test-features:
	@echo "test-features: no feature tests yet (tests/features/)"

# test-ui: the interface check, ui-check above.
test-ui: ui-check
