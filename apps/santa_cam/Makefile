# Santa Cam — photographs Santa Claus when he comes into the camera's view.
# See docs/BUILD.md.  Building, signing and installing are lib/make/app.mk's.

HERMIT_ROOT ?= $(abspath $(CURDIR)/../..)
IDENT      = SANTA_CAM
FRAMEWORKS = Cocoa AVFoundation CoreImage CoreMedia CoreVideo QuartzCore Vision
SHARED_UI  = shared_ui shared_tool_panel shared_commands shared_menus
include $(HERMIT_ROOT)/lib/make/app.mk

OBJS = $(call objects,$(wildcard src/*.c src/*.m)) $(SHARED_UI_OBJS)

# What the feature and interface tests link: all but main().
APP_OBJS = $(filter-out build/main.o,$(OBJS))

$(APP_BIN): $(OBJS)

$(BUNDLE): $(APP_BIN) $(BUNDLE_DEPS)
	$(begin_bundle)
	$(end_bundle)

run: all
	@open $(BUNDLE)

# ── Tests ────────────────────────────────────────────────────────────────
# None opens the camera: frames are made up, and photos go to dev/test.

# The motion detector, plain C.
test-unit: build/motion_test
	build/motion_test
	@echo "test-unit: ok"

build/motion_test: tests/unit/motion_test.c $(CHECK_H) build/motion.o $(MAKEFILES_USED) | build
	$(CC) $(CFLAGS) $(TEST_FLAGS) $(LDFLAGS) -o $@ $< build/motion.o

build/watcher_test: tests/features/watcher_test.m $(CHECK_H) $(APP_OBJS) $(MAKEFILES_USED) | build
	$(CC) $(MFLAGS) $(TEST_FLAGS) $(LDFLAGS) -o $@ $< $(APP_OBJS) $(LDLIBS)

test-features: build/watcher_test
	$(call run_tests,build/watcher_test,"$(TEST_HOME)")
	@echo "test-features: ok"

# The window built in-process, with light and dark snapshots in dev/snapshots.
build/ui_check: tests/ui/ui_check.m $(CHECK_H) $(APP_OBJS) $(MAKEFILES_USED) | build
	$(CC) $(MFLAGS) $(TEST_FLAGS) $(LDFLAGS) -o $@ $< $(APP_OBJS) $(LDLIBS)

test-ui: build/ui_check
	@rm -rf dev/snapshots && mkdir -p dev/snapshots
	$(call run_tests,build/ui_check,$(CURDIR)/dev/snapshots)
	@echo "test-ui: ok"
