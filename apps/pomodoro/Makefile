# Pomodoro — a timer for the Pomodoro technique.  See docs/BUILD.md.
# Building, signing and installing are lib/make/app.mk's.

HERMIT_ROOT ?= $(abspath $(CURDIR)/../..)
IDENT      = POMODORO
FRAMEWORKS = Cocoa AVFoundation
PKGS       = sqlite3
STATIC_SQLITE = 1
SHARED_UI  = shared_ui shared_tool_panel shared_settings shared_commands shared_menus \
             shared_menu_bar
include $(HERMIT_ROOT)/lib/make/app.mk

SOUND    = resources/ticking.mp3
OBJS     = $(call objects,$(wildcard src/*.c src/*.m)) $(SHARED_UI_OBJS) $(SHARED_DATA_OBJS)
# What the tests link: all but main().
APP_OBJS = $(filter-out build/main.o,$(OBJS))

$(APP_BIN): $(OBJS)

$(BUNDLE): $(APP_BIN) $(BUNDLE_DEPS) $(SOUND)
	$(begin_bundle)
	@cp $(SOUND) $(RSRC)/
	$(end_bundle)

# On the tasks of Tasks' development database, never on the user's.
DEV_TASKS = $(HERMIT_ROOT)/apps/tasks
DEV_SHARED_DB = $(DEV_TASKS)/dev/data/shared_data.db

run: all
	@[ -f "$(DEV_SHARED_DB)" ] || $(MAKE) -C $(DEV_TASKS) seed
	@HERMIT_SHARED_DB="$(DEV_SHARED_DB)" $(APP_BIN)

# ── Developer tools ──────────────────────────────────────────────────────
.PHONY: focus-tool

# Draw the icon again: make icon
include $(HERMIT_ROOT)/lib/make/draw_icon.mk

# Do Not Disturb from the command line: build/focus_tool on|off
focus-tool: build/focus_tool

build/focus_tool: tools/focus_tool.m build/focus.o $(MAKEFILES_USED) | build
	$(CC) $(MFLAGS) $(LDFLAGS) -o $@ $< build/focus.o -framework Cocoa

# ── Tests ────────────────────────────────────────────────────────────────
# Each has a home folder of its own under dev/test, so the real options are
# not touched, and none switches the Mac's Do Not Disturb.
TEST_ENV = HOME="$(TEST_HOME)" CFFIXED_USER_HOME="$(TEST_HOME)"

define link_test
	$(CC) $(MFLAGS) $(TEST_FLAGS) $(LDFLAGS) -o $@ $< $(APP_OBJS) $(LDLIBS)
endef

# The rules, plain C.
test-unit: build/pomodoro_state_test
	$(call run_tests,$<)
	@echo "test-unit: ok"

build/pomodoro_state_test: tests/unit/pomodoro_state_test.c $(CHECK_H) build/pomodoro_state.o $(MAKEFILES_USED) | build
	$(CC) $(CFLAGS) $(TEST_FLAGS) $(LDFLAGS) -o $@ $< build/pomodoro_state.o

# The timer and its options, with a stand-in for Do Not Disturb, and the
# tasks, in a database of the test's own.
test-features: build/timer_test build/task_book_test
	$(call run_tests,$^)
	@echo "test-features: ok"

build/timer_test build/task_book_test: build/%: tests/features/%.m $(CHECK_H) $(APP_OBJS) $(MAKEFILES_USED) | build
	$(link_test)

# The windows built in-process, with light and dark snapshots in dev/snapshots.
test-ui: build/ui_check
	@rm -rf dev/snapshots && mkdir -p dev/snapshots
	$(call run_tests,$<,$(CURDIR)/dev/snapshots)
	@echo "test-ui: ok"

# It finds the icon beside itself, in build/.
build/ui_check: tests/ui/ui_check.m $(CHECK_H) $(APP_OBJS) $(ICON) $(MAKEFILES_USED) | build
	$(link_test)
