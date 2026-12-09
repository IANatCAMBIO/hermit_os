# Solitaire — small AppKit Klondike game. See BUILD.md.

APP      := Solitaire.app
BUILD    := build
PREFIX   ?= $(HOME)/Applications

CC       := clang
MINOS    := -mmacosx-version-min=14.0
WARN     := -Wall -Wextra -Werror -Os -flto $(MINOS)
CFLAGS   := -std=c11 $(WARN)
OBJCFLAGS := -fobjc-arc $(WARN)
LDFLAGS  := -framework AppKit -framework QuartzCore -flto -Wl,-dead_strip $(MINOS)

OBJS := $(BUILD)/game.o $(BUILD)/card_images.o $(BUILD)/cascade_view.o $(BUILD)/high_scores.o $(BUILD)/board_view.o $(BUILD)/main.o

.PHONY: all run install clean test

all: $(APP)

$(BUILD):
	mkdir -p $(BUILD)

$(BUILD)/%.o: src/%.c src/game.h | $(BUILD)
	$(CC) $(CFLAGS) -c $< -o $@

$(BUILD)/%.o: src/%.m src/*.h | $(BUILD)
	$(CC) $(OBJCFLAGS) -c $< -o $@

$(APP): $(OBJS) Info.plist $(BUILD)/Solitaire.icns
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources
	cp Info.plist $(APP)/Contents/Info.plist
	cp $(BUILD)/Solitaire.icns $(APP)/Contents/Resources/Solitaire.icns
	$(CC) $(LDFLAGS) $(OBJS) -o $(APP)/Contents/MacOS/Solitaire
	strip -x $(APP)/Contents/MacOS/Solitaire
	codesign --force --sign - $(APP)

# App icon: the ace of spades, rendered at every size by a build-time tool
# that shares the game's card drawing code.
$(BUILD)/make_icon: tools/make_icon.m $(BUILD)/card_images.o $(BUILD)/game.o src/card_images.h | $(BUILD)
	$(CC) $(OBJCFLAGS) -Isrc tools/make_icon.m $(BUILD)/card_images.o $(BUILD)/game.o $(LDFLAGS) -o $@

$(BUILD)/Solitaire.icns: $(BUILD)/make_icon
	rm -rf $(BUILD)/Solitaire.iconset
	$(BUILD)/make_icon $(BUILD)/Solitaire.iconset
	iconutil -c icns $(BUILD)/Solitaire.iconset -o $@

run: $(APP)
	open $(APP)

install: $(APP)
	mkdir -p $(PREFIX)
	rm -rf $(PREFIX)/$(APP)
	cp -R $(APP) $(PREFIX)/

test: $(BUILD)/test_game
	$(BUILD)/test_game

$(BUILD)/test_game: test/test_game.c src/game.c src/game.h | $(BUILD)
	$(CC) $(CFLAGS) -Isrc test/test_game.c src/game.c -o $@

clean:
	rm -rf $(BUILD) $(APP)
