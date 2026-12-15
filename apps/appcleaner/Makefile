CC      = clang
CFLAGS  = -Wall -Wextra -Wpedantic -O2 -std=c11 -Isrc
OBJCFLAGS = -Wall -Wextra -O2 -std=gnu11 -fobjc-arc -Isrc
BIN     = appcleaner
BUNDLE  = AppCleaner.app
ICON    = AppCleaner.icns
ICON_SRC = Red Bucket and Yellow Sponge Cutout.png
APPDIR  ?= $(HOME)/Applications

# macOS ties privacy grants (App Management, Automation) to the app's
# signature: for an ad-hoc ("-") signature that is the exact build, so every
# rebuild loses the grant; for a certificate it is the bundle ID plus the
# certificate, which rebuilds keep. Defaults to the first "Apple Development"
# identity in the keychain, else ad hoc. Override with
#   make CODESIGN_IDENTITY="..."   (list: security find-identity -v -p codesigning)
# A changed identity needs `make clean` (or `make -B`) to re-sign.
ifeq ($(origin CODESIGN_IDENTITY),undefined)
CODESIGN_IDENTITY := $(or $(shell security find-identity -v -p codesigning 2>/dev/null \
    | sed -n 's/.*"\(Apple Development: [^"]*\)".*/\1/p' | head -n 1),-)
endif
SRC      = src/main.c src/apps.c src/scan.c src/clean.c src/disk.c src/util.c src/stub.c
OBJ      = $(SRC:.c=.o)
GUI_OBJ  = src/gui.o src/orphan.o src/scan.o src/apps.o src/util.o
# The engine objects the tests link against: everything but the two main()s.
TEST_OBJ = src/orphan.o src/scan.o src/apps.o src/util.o
TEST_DIR = build/tests

all: $(BIN) $(BUNDLE)

$(BIN): $(OBJ)
	$(CC) -o $@ $^

# AppCleanerBuildDate (UTC, ISO 8601) is stamped into Info.plist for the
# About panel's version line.
$(BUNDLE): $(GUI_OBJ) Info.plist $(ICON)
	rm -rf $@
	mkdir -p $@/Contents/MacOS $@/Contents/Resources
	$(CC) -o $@/Contents/MacOS/AppCleaner $(GUI_OBJ) -framework Cocoa
	cp Info.plist $@/Contents/Info.plist
	plutil -insert AppCleanerBuildDate -string "$$(date -u +%Y-%m-%dT%H:%M:%SZ)" $@/Contents/Info.plist
	cp $(ICON) $@/Contents/Resources/$(ICON)
	codesign --force --sign "$(CODESIGN_IDENTITY)" $@

src/%.o: src/%.c
	$(CC) $(CFLAGS) -c -o $@ $<

src/gui.o: src/gui.m src/orphan.h src/scan.h src/apps.h src/util.h
	$(CC) $(OBJCFLAGS) -c -o $@ $<

# Regenerate the committed icon from its artwork (needs Pillow).
icon:
	python3 make_icon.py "$(ICON_SRC)" $(ICON)

run: $(BUNDLE)
	open $(BUNDLE)

# A running copy is stopped first (SIGTERM, then SIGKILL after 5 s) and
# reopened afterwards, so the new build is what runs.
INSTALLED_BIN = $(APPDIR)/$(BUNDLE)/Contents/MacOS/AppCleaner

install: $(BUNDLE)
	@mkdir -p "$(APPDIR)"
	@running=0; \
	if pgrep -qxf "$(INSTALLED_BIN)"; then \
	    running=1; \
	    pkill -TERM -xf "$(INSTALLED_BIN)"; \
	    for i in 1 2 3 4 5 6 7 8 9 10; do \
	        pgrep -qxf "$(INSTALLED_BIN)" || break; sleep 0.5; \
	    done; \
	    pkill -KILL -xf "$(INSTALLED_BIN)" 2>/dev/null; \
	    echo "Stopped the running AppCleaner"; \
	fi; \
	rm -rf "$(APPDIR)/$(BUNDLE)" && \
	cp -R $(BUNDLE) "$(APPDIR)/$(BUNDLE)" && \
	echo "Installed to $(APPDIR)/$(BUNDLE)" && \
	if [ $$running = 1 ]; then open "$(APPDIR)/$(BUNDLE)"; fi

# The command-line tool goes to /usr/local/bin, which is root-owned: run
# `sudo make install-cli`. block.png, the stubs' icon, is optional and not in
# the repository (third-party artwork); without it stubs get the default icon.
install-cli: $(BIN)
	install -m 755 $(BIN) /usr/local/bin/$(BIN)
	if [ -f block.png ]; then install -m 644 block.png /usr/local/bin/block.png; fi

# Release checks. None of these is a dependency of all, run or install: run
# `make test` when a release is being cut, not on every build.
test: test-build test-unit

# Build everything from scratch with warnings fatal, then check the bundle is
# well formed and signed.
test-build:
	$(MAKE) clean
	$(MAKE) all CFLAGS="$(CFLAGS) -Werror" OBJCFLAGS="$(OBJCFLAGS) -Werror"
	plutil -lint $(BUNDLE)/Contents/Info.plist
	test -x $(BUNDLE)/Contents/MacOS/AppCleaner
	codesign --verify --strict $(BUNDLE)
	@echo "test-build: ok"

# The leftover-file scanner and the string helpers it is built on, driven over
# a scratch home directory. Touches no real data.
test-unit: $(TEST_OBJ)
	mkdir -p $(TEST_DIR)
	$(CC) $(CFLAGS) -o $(TEST_DIR)/orphan_test tests/orphan_test.c $(TEST_OBJ)
	$(TEST_DIR)/orphan_test

clean:
	rm -rf $(OBJ) src/gui.o src/orphan.o $(BIN) $(BUNDLE) build

.PHONY: all icon run install install-cli test test-build test-unit clean
