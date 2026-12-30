# AppCleaner — uninstaller, as an app and a command-line tool.  See
# docs/BUILD.md.  Building, signing and installing are lib/make/app.mk's.
#
#   sudo make install-cli   the tool, in /usr/local/bin

HERMIT_ROOT ?= $(abspath $(CURDIR)/../..)
IDENT      = CLEANER
FRAMEWORKS = Cocoa
SHARED_UI  = shared_ui shared_subprocess shared_claude shared_tool_panel shared_progress shared_settings shared_commands shared_menus
include $(HERMIT_ROOT)/lib/make/app.mk

CFLAGS += -Wpedantic

# The engine: no interface, shared by the app, the tool and the tests.
ENGINE_OBJS = $(call objects,apps.c clean.c orphan.c scan.c stub.c util.c)

# The interface; tool.c and disk.c are the command's alone.
UI_OBJS = $(call objects,$(wildcard src/*.m)) $(SHARED_UI_OBJS)

# What the feature and interface tests link: all but main().
APP_OBJS = $(filter-out build/main.o,$(UI_OBJS)) $(ENGINE_OBJS)

$(APP_BIN): $(UI_OBJS) $(ENGINE_OBJS)

$(BUNDLE): $(APP_BIN) $(BUNDLE_DEPS) resources/stub_icon.png
	$(begin_bundle)
	@cp resources/stub_icon.png $(RSRC)/
	$(end_bundle)

run: all
	@open $(BUNDLE)

# ── The command-line tool ────────────────────────────────────────────────
# The stubs' icon (resources/stub_icon.png) ships in the app; the tool takes
# it from the installed app, so the two never differ.
TOOL      = build/appcleaner
CLI_DIR   = /usr/local/bin
STUB_ICON = $(abspath $(INSTALL_DIR))/$(RSRC)/stub_icon.png

all: $(TOOL)

build/tool.o: CFLAGS += -DSTUB_ICON_PATH='"$(STUB_ICON)"'

$(TOOL): $(call objects,tool.c disk.c) $(ENGINE_OBJS)
	$(CC) $(LDFLAGS) -o $@ $^

# /usr/local/bin is root-owned.  Run `make install` first, then
# `sudo make install-cli`: the tool is then already built as you, with the
# stubs' icon path in your INSTALL_DIR rather than root's.
.PHONY: install-cli
install-cli: $(TOOL)
	install -d $(CLI_DIR)
	install -m 755 $(TOOL) $(CLI_DIR)/appcleaner

# ── Tests ────────────────────────────────────────────────────────────────
# A home folder of each test's own, under dev/test.  No test moves anything
# to the Trash: macOS would use the real one.
TEST_ENV = HOME="$(TEST_HOME)" CFFIXED_USER_HOME="$(TEST_HOME)"

# The leftover-file scanner and the string helpers it is built on, driven
# over a scratch home directory, and the stub placeholder, built in a
# scratch directory.  Touches no real data.
UNIT_BINS = $(patsubst tests/unit/%.c,build/%,$(wildcard tests/unit/*_test.c))

$(UNIT_BINS): build/%: tests/unit/%.c $(CHECK_H) $(ENGINE_OBJS) $(MAKEFILES_USED) | build
	$(CC) $(CFLAGS) $(TEST_FLAGS) $(LDFLAGS) -o $@ $< $(ENGINE_OBJS)

test-unit: $(UNIT_BINS)
	@for t in $(UNIT_BINS); do echo "== $$t"; ./$$t || exit 1; done
	@echo "test-unit: ok"

# What the window does without the window: plans, Claude's answers, running
# other programs.
FEATURE_BINS = $(patsubst tests/features/%.m,build/%,$(wildcard tests/features/*_test.m))

$(FEATURE_BINS): build/%: tests/features/%.m $(CHECK_H) $(APP_OBJS) $(MAKEFILES_USED) | build
	$(CC) $(MFLAGS) $(TEST_FLAGS) $(LDFLAGS) -o $@ $< $(APP_OBJS) $(LDLIBS)

test-features: $(FEATURE_BINS)
	$(call run_tests,$(FEATURE_BINS))
	@echo "test-features: ok"

# The windows built in-process on made-up plans, with light and dark
# snapshots in dev/snapshots.
UI_CHECK = build/ui_check

$(UI_CHECK): tests/ui/ui_check.m $(CHECK_H) $(APP_OBJS) $(MAKEFILES_USED) | build
	$(CC) $(MFLAGS) $(TEST_FLAGS) $(LDFLAGS) -o $@ $< $(APP_OBJS) $(LDLIBS)

test-ui: $(UI_CHECK)
	@rm -rf dev/snapshots && mkdir -p dev/snapshots
	$(call run_tests,$(UI_CHECK),$(CURDIR)/dev/snapshots)
	@echo "test-ui: ok"
