# =============================================================================
# Hermit OS Database Manager — Makefile
#
#   make            build hermit_db.app
#   make run        run the daemon on a sandbox database in dev/data
#   make test       the release checks: test-build test-unit test-features
#                   test-ui test-skill (never part of all/run/install)
#   make install    install the bundle in ~/Applications and the agent
#                   skill (skill/) in ~/.claude/skills/hermit_data
#   make clean      remove build/ and the bundle (dev/ is kept)
#   make clean-dev  remove dev/ (the sandbox and test data)
#
# skill/ is the hermit_data agent skill: how an AI agent reads and changes
# the database this app keeps.  Its own Makefile builds and tests it
# (test-skill below runs that); it needs MacPorts glib2 and apps/notes
# in this repository.
#
# Requires the Xcode command-line tools, MacPorts sqlite3 + pkgconf, and
# lib/shared_data and lib/shared_ui in this repository.  See docs/BUILD.md.
# =============================================================================

# Building, signing and installing are lib/make/app.mk's.  The names of
# things live in src/identity.h and nowhere else.
HERMIT_ROOT ?= $(abspath $(CURDIR)/../..)
IDENT       = CDB
# SQLite, MacPorts' build.
PKGS        = sqlite3
FRAMEWORKS  = Cocoa ServiceManagement UniformTypeIdentifiers CoreFoundation
SHARED_UI   = shared_ui shared_menus shared_tool_panel
VAULT_PROOF_DIR ?= $(HERMIT_ROOT)/lib/vault_proof
DEFS        = -DCDB_VERSION='"$(VERSION)"' -I $(VAULT_PROOF_DIR)/src
# The agent skill goes in with the app.
AFTER_INSTALL = $(MAKE) -s -C skill install
include $(HERMIT_ROOT)/lib/make/app.mk

# The core: no UI, shared by the app and the tests.
CORE_LIBS = $(PKG_LIBS) -framework CoreFoundation
CORE_OBJS = $(call objects,$(wildcard src/*.c)) build/shared_db.o build/shared_lock.o
UI_OBJS   = $(call objects,$(wildcard src/*.m)) $(SHARED_UI_OBJS)
APP_OBJS  = $(CORE_OBJS) $(filter-out build/main.o,$(UI_OBJS))

.PHONY: test-skill

$(APP_BIN): $(CORE_OBJS) $(UI_OBJS)

# The PNGs the app loads by name, as src/identity.h spells them.
IMAGES = $(addprefix resources/,$(call ident,CDB_APP_ICON) $(call ident,CDB_MENU_BAR_ICON))

$(BUNDLE): $(APP_BIN) $(BUNDLE_DEPS) src/identity.h $(IMAGES)
	$(begin_bundle)
	@cp $(IMAGES) $(RSRC)/
	$(end_bundle)

# ── The sandbox ─────────────────────────────────────────────────────────────
# Every run and test from this tree sets HERMIT_SHARED_DB to a file under
# dev/ (gitignored), so the per-user database in ~/Library/Application
# Support/Hermit OS is never touched.  The daemon creates the sandbox
# database itself on its first run — that is its job.
DEV_DATA = $(CURDIR)/dev/data
override DEV_SHARED_DB = $(DEV_DATA)/shared_data.db

# run: the daemon in the foreground on the sandbox, its log on this
# terminal.  Quit it from its menu, or with Ctrl-C.
run: $(BUNDLE)
	@mkdir -p "$(DEV_DATA)"
	@echo "HERMIT_SHARED_DB=$(DEV_SHARED_DB)"
	@HERMIT_SHARED_DB="$(DEV_SHARED_DB)" $(APP_BIN)

# ── Release checks ───────────────────────────────────────────────────────
# Not dependencies of all/run/install: they run only when asked for (a
# release).  Every test gets a scratch folder of its own under dev/test,
# with HERMIT_SHARED_DB pointing inside it.

test: test-skill

# Unit (tests/unit/*_test.c) and feature (tests/features/*_test.c) tests
# link the core alone: no AppKit, no display.  The UI check
# (tests/ui/ui_check.m) links every app object but main.o and runs from a
# bundle of its own that borrows the app's Resources, so the icon loads.
UNIT_BINS    = $(patsubst tests/unit/%.c,build/unit_%,$(wildcard tests/unit/*_test.c))
FEATURE_BINS = $(patsubst tests/features/%.c,build/feature_%,$(wildcard tests/features/*_test.c))
UI_CHECK     = build/ui_check.app

build/unit_%: tests/unit/%.c $(CHECK_H) $(CORE_OBJS) $(MAKEFILES_USED) | build
	$(CC) $(CFLAGS) $(TEST_FLAGS) $(LDFLAGS) -o $@ $< $(CORE_OBJS) $(CORE_LIBS)

build/feature_%: tests/features/%.c $(CHECK_H) $(CORE_OBJS) $(MAKEFILES_USED) | build
	$(CC) $(CFLAGS) $(TEST_FLAGS) $(LDFLAGS) -o $@ $< $(CORE_OBJS) $(CORE_LIBS)

$(UI_CHECK): tests/ui/ui_check.m $(CHECK_H) $(APP_OBJS) $(BUNDLE) $(MAKEFILES_USED) | build
	@rm -rf $@ && mkdir -p $@/Contents/MacOS
	$(CC) $(MFLAGS) $(TEST_FLAGS) $(LDFLAGS) -o $@/Contents/MacOS/ui_check $< $(APP_OBJS) $(LDLIBS)
	@ln -s $(CURDIR)/$(RSRC) $@/Contents/Resources

test-unit: $(UNIT_BINS)
	$(call run_tests,$(UNIT_BINS))
	@echo "test-unit: ok"

test-features: $(FEATURE_BINS)
	$(call run_tests,$(FEATURE_BINS))
	@echo "test-features: ok"

# test-ui: the window built in-process on a scratch database, its chrome
# checked, light and dark PNG snapshots written to dev/snapshots.
VAULT_SAMPLE = $(HERMIT_ROOT)/apps/vault/tests/data/test_password_1234.kdbx

test-ui: $(UI_CHECK)
	@rm -rf dev/snapshots && mkdir -p dev/snapshots
	$(call run_tests,$(UI_CHECK),$(CURDIR)/dev/snapshots $(VAULT_SAMPLE))
	@echo "test-ui: ok"

# test-skill: the agent skill's tests (skill/Makefile): its Python scripts
# checked against this app's shared module and the Notes app's own model
# code, on staged databases under skill/dev/test/.
test-skill:
	@$(MAKE) -C skill test
	@echo "test-skill: ok"
