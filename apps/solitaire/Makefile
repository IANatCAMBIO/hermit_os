# Solitaire — small AppKit Klondike game.  See docs/BUILD.md.  Building,
# signing and installing are lib/make/app.mk's.

HERMIT_ROOT ?= $(abspath $(CURDIR)/../..)
APP_NAME   = Solitaire
FRAMEWORKS = AppKit QuartzCore
SHARED_UI  = shared_menus shared_ui shared_tool_panel
include $(HERMIT_ROOT)/lib/make/app.mk

# A small program, built for size.
CFLAGS  += -Os -flto
MFLAGS  += -Os -flto
LDFLAGS += -Os -flto -Wl,-dead_strip -Wl,-x

$(APP_BIN): $(call objects,$(wildcard src/*.c src/*.m)) $(SHARED_UI_OBJS)

$(BUNDLE): $(APP_BIN) $(BUNDLE_DEPS)
	$(begin_bundle)
	$(end_bundle)

run: all
	@open $(BUNDLE)

# The rules and the scoring, plain C: no AppKit, no display.
test-unit: build/game_test
	build/game_test
	@echo "test-unit: ok"

build/game_test: tests/unit/game_test.c $(CHECK_H) build/game.o $(MAKEFILES_USED) | build
	$(CC) $(CFLAGS) $(TEST_FLAGS) $(LDFLAGS) -o $@ $< build/game.o
