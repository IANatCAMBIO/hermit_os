# Shepherd — Claude Code's running instances, sessions, context files and
# backups in one window.  See docs/BUILD.md.  Building, signing and
# installing are lib/make/app.mk's.

HERMIT_ROOT ?= $(abspath $(CURDIR)/../..)
IDENT      = SHEPHERD
FRAMEWORKS = Cocoa UniformTypeIdentifiers
SHARED_UI  = shared_ui shared_tool_panel shared_progress shared_settings shared_commands shared_menus \
             shared_sidebar shared_subprocess shared_list_pane shared_menu_bar
include $(HERMIT_ROOT)/lib/make/app.mk

OBJS     = $(call objects,$(wildcard src/*.m src/*.c)) $(SHARED_UI_OBJS)
# What the tests link: all but main().
APP_OBJS = $(filter-out build/main.o,$(OBJS))

$(APP_BIN): $(OBJS)

$(BUNDLE): $(APP_BIN) $(BUNDLE_DEPS)
	$(begin_bundle)
	$(end_bundle)

run: all
	@open $(BUNDLE)

# ── Tests ────────────────────────────────────────────────────────────────
# Each has a home folder of its own under dev/test with a made-up ~/.claude
# in it; the real one is never read or written.
TEST_ENV = HOME="$(TEST_HOME)" CFFIXED_USER_HOME="$(TEST_HOME)"

UNIT_BINS    = $(patsubst tests/unit/%.m,build/%,$(wildcard tests/unit/*_test.m))
FEATURE_BINS = $(patsubst tests/features/%.m,build/%,$(wildcard tests/features/*_test.m))
UI_CHECK     = build/ui_check

define link_test
	$(CC) $(MFLAGS) $(TEST_FLAGS) $(LDFLAGS) -o $@ $< $(APP_OBJS) $(LDLIBS)
endef

$(UNIT_BINS): build/%: tests/unit/%.m $(CHECK_H) $(APP_OBJS) $(MAKEFILES_USED) | build
	$(link_test)

$(FEATURE_BINS): build/%: tests/features/%.m $(CHECK_H) $(APP_OBJS) $(MAKEFILES_USED) | build
	$(link_test)

$(UI_CHECK): tests/ui/ui_check.m $(CHECK_H) $(APP_OBJS) $(MAKEFILES_USED) | build
	$(link_test)

# Reading transcripts, sessions and context files.
test-unit: $(UNIT_BINS)
	$(call run_tests,$(UNIT_BINS))
	@echo "test-unit: ok"

# Backing up, restoring and cleaning up a scratch home folder.
test-features: $(FEATURE_BINS)
	$(call run_tests,$(FEATURE_BINS))
	@echo "test-features: ok"

# The windows built in-process, with light and dark snapshots in dev/snapshots.
test-ui: $(UI_CHECK)
	@rm -rf dev/snapshots && mkdir -p dev/snapshots
	$(call run_tests,$(UI_CHECK),$(CURDIR)/dev/snapshots)
	@echo "test-ui: ok"
