# Files — a file manager.  See docs/BUILD.md.  Building, signing and
# installing are lib/make/app.mk's.

HERMIT_ROOT ?= $(abspath $(CURDIR)/../..)
IDENT          = FILES
FRAMEWORKS     = Cocoa CoreServices QuickLookThumbnailing UniformTypeIdentifiers ServiceManagement Quartz
# Files corrects the paths of tasks' attachments in the shared database
# (src/task_links.m).  A file manager must open without MacPorts there.
PKGS           = sqlite3
STATIC_SQLITE  = 1
SHARED_UI      = shared_ui shared_menus shared_tool_panel shared_settings shared_progress shared_subprocess
include $(HERMIT_ROOT)/lib/make/app.mk

OBJS     = $(call objects,$(wildcard src/*.m)) $(SHARED_UI_OBJS) \
           build/shared_db.o build/shared_query.o build/shared_attachments.o
APP_OBJS = $(filter-out build/main.o,$(OBJS))

$(APP_BIN): $(OBJS)

# The images the app loads by name.  Named one by one rather than taken with
# a wildcard over resources/*.png, which also holds app_icon.png, the icon's
# source.  Adding an image here is what it takes to bundle it.
IMAGES   = resources/documents.png resources/git96.png

$(BUNDLE): $(APP_BIN) $(BUNDLE_DEPS) $(IMAGES)
	$(begin_bundle)
	@cp -X $(IMAGES) $(RSRC)/
	$(end_bundle)

run: all
	@open $(BUNDLE)

# Engine tests: tests/unit/*_test.m linked against the app's objects (all but
# main.o), run against a scratch folder, small disk images and a shared
# database of their own under dev/test.
TEST_BINS = $(patsubst tests/unit/%.m,build/%,$(wildcard tests/unit/*_test.m))

build/%_test: tests/unit/%_test.m $(CHECK_H) $(APP_OBJS) $(MAKEFILES_USED) | build
	$(CC) $(MFLAGS) $(TEST_FLAGS) $(LDFLAGS) -o $@ $< $(APP_OBJS) $(LDLIBS)

test-unit: $(TEST_BINS)
	$(call run_tests,$(TEST_BINS))
	@echo "test-unit: ok"

# test-ui: tests/ui/ui_check.m linked against every app object but main.o.
# It builds the real windows in this process, checks the chrome (titled
# window, expanded toolbar, no header bar), renders light and dark PNG
# snapshots to build/snapshots, and checks that a closed browser window is
# released. In-process, so it needs no Screen Recording or Accessibility
# grant. It runs from a throwaway bundle under build/ so the app icon is
# found the way the app finds it.
UI_CHECK_APP  = build/ui_check.app/Contents
UI_CHECK_BIN  = $(UI_CHECK_APP)/MacOS/ui_check
SNAPSHOT_DIR  = build/snapshots

$(UI_CHECK_BIN): tests/ui/ui_check.m $(CHECK_H) $(APP_OBJS) $(ICON) $(MAKEFILES_USED) | build
	@rm -rf build/ui_check.app && mkdir -p $(UI_CHECK_APP)/MacOS $(UI_CHECK_APP)/Resources
	@cp $(ICON) $(IMAGES) $(UI_CHECK_APP)/Resources/
	$(CC) $(MFLAGS) $(TEST_FLAGS) $(LDFLAGS) -o $@ $< $(APP_OBJS) $(LDLIBS)

test-ui: $(UI_CHECK_BIN)
	@rm -rf $(SNAPSHOT_DIR)
	$(call run_tests,build/ui_check.app,"$(CURDIR)/$(SNAPSHOT_DIR)")
	@echo "test-ui: ok"
