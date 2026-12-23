# =============================================================================
# Notes — Makefile
#
#   make            build Notes.app
#   make run        run the app on the development data in dev/data
#   make seed       (re)create the development database in dev/data
#   make test       the release checks: test-build test-unit (model, core)
#                   test-features test-ui (the UI tests)
#   make ui-check   the windows built in-process: snapshots in dev/snapshots,
#                   ownership and memory checks (part of test-ui)
#   make bnbf-scan  build/bnbf_scan, the blob round-trip scan (tools/)
#   make install    install the bundle in ~/Applications
#   make clean      remove build/ and the bundle (dev/ is kept)
#   make clean-dev  remove dev/ (development and test data)
#
# Requires the Xcode command-line tools, MacPorts glib2 + sqlite3 + pkgconf,
# and lib/shared_data and lib/shared_ui in this repository.
# See docs/BUILD.md.
# =============================================================================

# Building, signing and installing are lib/make/app.mk's.  The names of
# things live in src/identity.h and nowhere else.
HERMIT_ROOT ?= $(abspath $(CURDIR)/../..)
IDENT      = ON
# GLib (phase one keeps it in the core) and SQLite, both from MacPorts.
PKGS       = glib-2.0 sqlite3
FRAMEWORKS = $(CORE_FRAMEWORKS) Cocoa CoreText UniformTypeIdentifiers Carbon EventKit CoreData QuartzCore
# The core's own: ImageIO is for image_io.c.
CORE_FRAMEWORKS = CoreFoundation CoreGraphics ImageIO
DEFS       = -DON_VERSION='"$(VERSION)"'
# The ini moved into the Hermit OS folder.
BEFORE_INSTALL = sh "$(HERMIT_ROOT)/tools/migrate/one_folder.sh" Notes
include $(HERMIT_ROOT)/lib/make/app.mk

DATA_ENV := $(call ident,ON_DATA_DIR_ENV)
ifeq ($(DATA_ENV),)
$(error src/identity.h does not define ON_DATA_DIR_ENV)
endif
# The app loads its icon by the name identity.h gives it, so that name must
# be the one the shared icon recipe (lib/make/app_icon.mk) builds.
ifneq ($(call ident,ON_APP_ICON),$(notdir $(ICON)))
$(error src/identity.h: ON_APP_ICON is not $(notdir $(ICON)), the icon the bundle ships)
endif

GLIB_CFLAGS := $(shell $(PKGCONF) --cflags glib-2.0)
GLIB_LIBS   := $(shell $(PKGCONF) --libs glib-2.0)
CORE_LIBS    = $(PKG_LIBS) $(addprefix -framework ,$(CORE_FRAMEWORKS))

# The core: no UI, shared by the app, the development seeder and the tests.
CORE_SRCS = src/action_edit.c src/action_sync.c src/app_core.c src/app_lifecycle.c \
            src/bnbf.c src/config.c src/db.c \
            src/document.c src/export.c src/image_io.c \
            src/main_service.c src/search_job.c src/search_query.c \
            src/serialize.c src/utf_index.c
# Everything else in src/ is the app: its C (the editor's geometry and
# editing policy) and its Objective-C.
UI_C_SRCS = $(filter-out $(CORE_SRCS),$(wildcard src/*.c))
UI_M_SRCS = $(wildcard src/*.m)

CORE_OBJS = $(call objects,$(CORE_SRCS)) $(SHARED_DATA_OBJS)
UI_OBJS   = $(call objects,$(UI_C_SRCS) $(UI_M_SRCS)) $(SHARED_UI_OBJS)

.PHONY: seed ui-check bnbf-scan

$(APP_BIN): $(CORE_OBJS) $(UI_OBJS)

# README.md is what Help opens.  Toolbar glyphs are SF Symbols and need no
# files.
$(BUNDLE): $(APP_BIN) $(BUNDLE_DEPS) src/identity.h README.md
	$(begin_bundle)
	@cp README.md $(RSRC)/
	$(end_bundle)

# ── Development data ────────────────────────────────────────────────────────
# Every run and test from this tree sets NOTES_DATA_DIR, so the ini, the
# database and the lock all live under dev/ (gitignored) and the user's
# real data directory is never touched. DEV_DATA is the one a person looks
# at (`make run`); the tests use their own folders under dev/test.
DEV_DATA = $(CURDIR)/dev/data
override DEV_SHARED_DB = $(DEV_DATA)/shared_data.db
DEV_ENV  = $(DATA_ENV)="$(DEV_DATA)" HERMIT_SHARED_DB="$(DEV_SHARED_DB)"

build/dev_seed.o: tools/dev_seed.c $(MAKEFILES_USED) | build
	$(CC) $(CFLAGS) -c -o $@ $<

build/dev_seed: build/dev_seed.o $(CORE_OBJS)
	$(CC) $(LDFLAGS) -o $@ $^ $(CORE_LIBS)

# seed: a fresh, realistic database — nested folders, tags, pinned and
# trashed notes, every block kind, action items in several contexts —
# written through the core API by build/dev_seed. It refuses to run while
# an app holds dev/data.
seed: build/dev_seed
	@tools/seed_dev.sh "$(DEV_DATA)" "$(DEV_SHARED_DB)" build/dev_seed tests/data/composition.png tests/data/folder.png

# The development database is seeded once, when it does not exist yet.
$(DEV_SHARED_DB):
	@$(MAKE) seed

# run: the app in the foreground on the development data, its log on this
# terminal. Quit it with ⌘Q.
run: $(BUNDLE) $(DEV_SHARED_DB)
	@echo "$(DATA_ENV)=$(DEV_DATA)"
	@$(DEV_ENV) $(APP_BIN)

# ── Tests ───────────────────────────────────────────────────────────────────
# tests/unit/: the model test (test_document.c) links document.c and bnbf.c
# against GLib ALONE — which is what proves the block model needs nothing
# else. Every other unit test (*_test.c) links the whole core. Each test
# gets its own data directory under dev/test. Test names are unique across
# tests/unit, tests/features and tests/ui, so each builds to build/<name>.
TEST_SRCS  = $(wildcard tests/unit/*_test.c)
TEST_BINS  = $(patsubst tests/unit/%.c,build/%,$(TEST_SRCS))

build/test_document: tests/unit/test_document.c src/document.c src/bnbf.c \
                     src/document.h src/bnbf.h $(MAKEFILES_USED)
	$(CC) -std=c11 -O2 -Wall -Wextra -I src $(GLIB_CFLAGS) $(LDFLAGS) -o $@ \
	    tests/unit/test_document.c src/document.c src/bnbf.c $(GLIB_LIBS)

build/%_test.o: tests/unit/%_test.c $(CHECK_H) $(MAKEFILES_USED) | build
	$(CC) $(CFLAGS) $(TEST_FLAGS) -c -o $@ $<

build/%_test: build/%_test.o $(CORE_OBJS)
	$(CC) $(LDFLAGS) -o $@ $^ $(CORE_LIBS)

# The Objective-C tests — the UI tests (tests/ui/*_test.m) and the feature
# tests (tests/features/*_test.m) — link every app object except main.o, and
# run from a bundle of their own that borrows the app's Resources, so
# NSBundle.mainBundle finds the app icon.
UI_TEST_SRCS      = $(wildcard tests/ui/*_test.m)
UI_TEST_APPS      = $(patsubst tests/ui/%.m,build/%.app,$(UI_TEST_SRCS))
FEATURE_TEST_SRCS = $(wildcard tests/features/*_test.m)
FEATURE_TEST_APPS = $(patsubst tests/features/%.m,build/%.app,$(FEATURE_TEST_SRCS))
APP_OBJS          = $(CORE_OBJS) $(filter-out build/main.o,$(UI_OBJS))

build/%_test.o: tests/ui/%_test.m $(CHECK_H) $(MAKEFILES_USED) | build
	$(CC) $(MFLAGS) $(TEST_FLAGS) -c -o $@ $<

build/%_test.o: tests/features/%_test.m $(CHECK_H) $(MAKEFILES_USED) | build
	$(CC) $(MFLAGS) $(TEST_FLAGS) -c -o $@ $<

build/%_test.app: build/%_test.o $(APP_OBJS) $(BUNDLE)
	@rm -rf $@ && mkdir -p $@/Contents/MacOS
	$(CC) $(LDFLAGS) -o $@/Contents/MacOS/$*_test $< $(APP_OBJS) $(LDLIBS)
	@ln -s $(CURDIR)/$(RSRC) $@/Contents/Resources

.PRECIOUS: build/%_test.o

TEST_ENV = $(DATA_ENV)="$(TEST_HOME)"

test-unit: build/test_document $(TEST_BINS)
	@echo "== build/test_document"; ./build/test_document
	$(call run_tests,$(TEST_BINS))
	@echo "test-unit: ok"

# test-ui: the UI tests (tests/ui/*_test.m), run from bundles of their own.
test-ui: $(UI_TEST_APPS) $(BUNDLE)
	$(call run_tests,$(UI_TEST_APPS))
	@echo "test-ui: ok"

# ui-check: the in-process UI test on its own (tests/ui/ui_smoke_test.m): it
# builds the real windows on a test database, checks that closed windows
# are released, that open/close cycles do not grow the heap and that no
# full-size image is being held for a small view, and writes PNG snapshots
# of each window, light and dark, to dev/snapshots.  It needs no Screen
# Recording, Accessibility or Developer Tools permission — which is why it
# exists: `leaks`, `vmmap` and `footprint` stop for an authorisation prompt
# on a Mac with developer mode off.
ui-check: build/ui_smoke_test.app
	@rm -rf "$(TEST_DATA)/ui_smoke_test" && mkdir -p "$(TEST_DATA)/ui_smoke_test"
	@$(DATA_ENV)="$(TEST_DATA)/ui_smoke_test" \
	    HERMIT_SHARED_DB="$(TEST_DATA)/ui_smoke_test/shared_data.db" ./build/ui_smoke_test.app/Contents/MacOS/ui_smoke_test

# bnbf-scan: round-trips every note blob of a database COPY through the
# model and reports what the loader normalised (tools/bnbf_scan.c).
build/bnbf_scan: tools/bnbf_scan.c src/document.c src/bnbf.c src/document.h src/bnbf.h $(MAKEFILES_USED) | build
	$(CC) -std=c11 -O2 -Wall -Wextra -I src $(PKG_CFLAGS) $(LDFLAGS) -o $@ \
	    tools/bnbf_scan.c src/document.c src/bnbf.c $(PKG_LIBS)

bnbf-scan: build/bnbf_scan

# test-features: each user-visible feature driven through the app's own
# code on scratch data (tests/features/*_test.m), run from bundles of their
# own like the UI tests.
test-features: $(FEATURE_TEST_APPS) $(BUNDLE)
	$(call run_tests,$(FEATURE_TEST_APPS))
	@echo "test-features: ok"

