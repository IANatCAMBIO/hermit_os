# Solitaire — small AppKit Klondike game. See docs/BUILD.md.

APP      := Solitaire.app
BUILD    := build
PREFIX   ?= $(HOME)/Applications

# The bundle version (CFBundleShortVersionString); edit VERSION to change it.
VERSION  := $(strip $(shell cat VERSION))

CC       := clang
MINOS    := -mmacosx-version-min=14.0
WARN     := -Wall -Wextra -Werror -Os -flto $(MINOS)
CFLAGS   := -std=c11 $(WARN)
OBJCFLAGS := -fobjc-arc $(WARN)
LDFLAGS  := -framework AppKit -framework QuartzCore -flto -Wl,-dead_strip $(MINOS)

OBJS := $(BUILD)/game.o $(BUILD)/card_images.o $(BUILD)/cascade_view.o $(BUILD)/high_scores.o $(BUILD)/board_view.o $(BUILD)/main.o

.PHONY: all run install clean test

all: $(APP)

# The app icon: resources/app_icon.png packed into build/app_icon.icns
# ($(ICON)) by the one recipe every Hermit OS app shares.
HERMIT_ROOT ?= $(abspath $(CURDIR)/../..)
include $(HERMIT_ROOT)/lib/make/app_icon.mk

$(BUILD):
	mkdir -p $(BUILD)

$(BUILD)/%.o: src/%.c src/game.h | $(BUILD)
	$(CC) $(CFLAGS) -c $< -o $@

$(BUILD)/%.o: src/%.m src/*.h | $(BUILD)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(APP): $(OBJS) resources/Info.plist VERSION $(ICON)
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources
	cp resources/Info.plist $(APP)/Contents/Info.plist
	plutil -replace CFBundleShortVersionString -string "$(VERSION)" $(APP)/Contents/Info.plist
	plutil -replace CFBundleVersion -string "$(VERSION)" $(APP)/Contents/Info.plist
	cp $(ICON) $(APP)/Contents/Resources/app_icon.icns
	$(CC) $(LDFLAGS) $(OBJS) -o $(APP)/Contents/MacOS/Solitaire
	strip -x $(APP)/Contents/MacOS/Solitaire
	codesign --force --sign - $(APP)

run: $(APP)
	open $(APP)

install: $(APP)
	mkdir -p $(PREFIX)
	rm -rf $(PREFIX)/$(APP)
	cp -R $(APP) $(PREFIX)/

test: $(BUILD)/game_test
	$(BUILD)/game_test

$(BUILD)/game_test: tests/unit/game_test.c src/game.c src/game.h | $(BUILD)
	$(CC) $(CFLAGS) -Isrc tests/unit/game_test.c src/game.c -o $@

clean:
	rm -rf $(BUILD) $(APP)
