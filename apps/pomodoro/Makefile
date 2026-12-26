# Pomodoro — a timer for the Pomodoro technique.  See docs/BUILD.md.
# Building, signing and installing are lib/make/app.mk's.

HERMIT_ROOT ?= $(abspath $(CURDIR)/../..)
IDENT      = POMODORO
FRAMEWORKS = Cocoa AVFoundation
SHARED_UI  = shared_ui shared_tool_panel shared_settings shared_commands shared_menus
include $(HERMIT_ROOT)/lib/make/app.mk

SOUND    = resources/ticking.mp3
OBJS     = $(call objects,$(wildcard src/*.c src/*.m)) $(SHARED_UI_OBJS)
# What the tests link: all but main().
APP_OBJS = $(filter-out build/main.o,$(OBJS))

$(APP_BIN): $(OBJS)

$(BUNDLE): $(APP_BIN) $(BUNDLE_DEPS) $(SOUND)
	$(begin_bundle)
	@cp $(SOUND) $(RSRC)/
	$(end_bundle)

run: all
	@open $(BUNDLE)

# ── Developer tools ──────────────────────────────────────────────────────
.PHONY: icon focus-tool

# Draw the icon again: the master in icons/, and the app's own from it.
MASTER_ICON = $(HERMIT_ROOT)/icons/pomodoro.png

icon: build/draw_icon
	build/draw_icon 2048 $(MASTER_ICON)
	sips -z 1024 1024 $(MASTER_ICON) --out resources/app_icon.png >/dev/null
	@$(MAKE) -C $(HERMIT_ROOT)/icons

build/draw_icon: tools/draw_icon.c $(MAKEFILES_USED) | build
	$(CC) $(CFLAGS) -O3 -ffast-math $(LDFLAGS) -o $@ $< -framework ApplicationServices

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

# The timer and its options, with a stand-in for Do Not Disturb.
test-features: build/timer_test
	$(call run_tests,$<)
	@echo "test-features: ok"

build/timer_test: tests/features/timer_test.m $(CHECK_H) $(APP_OBJS) $(MAKEFILES_USED) | build
	$(link_test)

# The windows built in-process, with light and dark snapshots in dev/snapshots.
test-ui: build/ui_check
	@rm -rf dev/snapshots && mkdir -p dev/snapshots
	$(call run_tests,$<,$(CURDIR)/dev/snapshots)
	@echo "test-ui: ok"

build/ui_check: tests/ui/ui_check.m $(CHECK_H) $(APP_OBJS) $(MAKEFILES_USED) | build
	$(link_test)
