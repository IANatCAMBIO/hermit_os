# AppCleaner — uninstaller, as an app and a command-line tool.  See
# docs/BUILD.md.  Building, signing and installing are lib/make/app.mk's.
#
#   sudo make install-cli   the tool, in /usr/local/bin

HERMIT_ROOT ?= $(abspath $(CURDIR)/../..)
APP_NAME       = AppCleaner
BUILD_DATE_KEY = AppCleanerBuildDate
FRAMEWORKS     = Cocoa
include $(HERMIT_ROOT)/lib/make/app.mk

CFLAGS += -Wpedantic

# The engine: no interface, shared by the app, the tool and the tests.
ENGINE_OBJS = $(call objects,apps.c clean.c orphan.c scan.c stub.c util.c)

$(APP_BIN): build/gui.o $(ENGINE_OBJS)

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

build/main.o: CFLAGS += -DSTUB_ICON_PATH='"$(STUB_ICON)"'

$(TOOL): $(call objects,main.c disk.c) $(ENGINE_OBJS)
	$(CC) $(LDFLAGS) -o $@ $^

# /usr/local/bin is root-owned.  Run `make install` first, then
# `sudo make install-cli`: the tool is then already built as you, with the
# stubs' icon path in your INSTALL_DIR rather than root's.
.PHONY: install-cli
install-cli: $(TOOL)
	install -d $(CLI_DIR)
	install -m 755 $(TOOL) $(CLI_DIR)/appcleaner

# The leftover-file scanner and the string helpers it is built on, driven
# over a scratch home directory, and the stub placeholder, built in a
# scratch directory.  Touches no real data.
UNIT_BINS = $(patsubst tests/unit/%.c,build/%,$(wildcard tests/unit/*_test.c))

build/%_test: tests/unit/%_test.c $(CHECK_H) $(ENGINE_OBJS) $(MAKEFILES_USED) | build
	$(CC) $(CFLAGS) $(TEST_FLAGS) $(LDFLAGS) -o $@ $< $(ENGINE_OBJS)

test-unit: $(UNIT_BINS)
	@for t in $(UNIT_BINS); do echo "== $$t"; ./$$t || exit 1; done
	@echo "test-unit: ok"
