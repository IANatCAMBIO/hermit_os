CC      = clang
CFLAGS  = -Wall -Wextra -Wpedantic -O2 -std=c11 -Isrc
OBJCFLAGS = -Wall -Wextra -O2 -std=gnu11 -fobjc-arc -Isrc
BIN     = build/appcleaner
BUNDLE  = AppCleaner.app
APPDIR  ?= $(HOME)/Applications

# Where `make install-cli` puts the command-line tool.
CLI_DIR   = /usr/local/bin
# The stubs' icon (resources/stub_icon.png) ships in the app; the tool takes it
# from the copy `make install` puts in APPDIR, so the two never differ.
STUB_ICON = $(abspath $(APPDIR))/$(BUNDLE)/Contents/Resources/stub_icon.png

# The bundle version (CFBundleShortVersionString); edit VERSION to change it.
VERSION := $(strip $(shell cat VERSION))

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
# Every build product (objects, the command-line tool, test binaries) goes
# to build/, so nothing generated lands beside the sources.
OBJ      = $(SRC:src/%.c=build/%.o)
GUI_OBJ  = build/gui.o build/orphan.o build/scan.o build/apps.o build/util.o build/stub.o build/clean.o
# The engine objects the tests link against: everything but the two main()s.
TEST_OBJ = build/orphan.o build/scan.o build/apps.o build/util.o
TEST_DIR = build/tests

all: $(BIN) $(BUNDLE)

HERMIT_ROOT ?= $(abspath $(CURDIR)/../..)
include $(HERMIT_ROOT)/lib/make/app_icon.mk

build:
	@mkdir -p build

$(BIN): $(OBJ)
	$(CC) -o $@ $^

# Info.plist gets the version from VERSION, and AppCleanerBuildDate (UTC,
# ISO 8601) for the About panel's version line.
$(BUNDLE): $(GUI_OBJ) resources/Info.plist resources/stub_icon.png VERSION $(ICON)
	rm -rf $@
	mkdir -p $@/Contents/MacOS $@/Contents/Resources
	$(CC) -o $@/Contents/MacOS/AppCleaner $(GUI_OBJ) -framework Cocoa
	cp resources/Info.plist $@/Contents/Info.plist
	plutil -replace CFBundleShortVersionString -string "$(VERSION)" $@/Contents/Info.plist
	plutil -replace CFBundleVersion -string "$(VERSION)" $@/Contents/Info.plist
	plutil -insert AppCleanerBuildDate -string "$$(date -u +%Y-%m-%dT%H:%M:%SZ)" $@/Contents/Info.plist
	cp $(ICON) $@/Contents/Resources/app_icon.icns
	cp resources/stub_icon.png $@/Contents/Resources/stub_icon.png
	codesign --force --sign "$(CODESIGN_IDENTITY)" $@

build/%.o: src/%.c | build
	$(CC) $(CFLAGS) -c -o $@ $<

build/main.o: CFLAGS += -DSTUB_ICON_PATH='"$(STUB_ICON)"'

build/gui.o: src/gui.m src/orphan.h src/scan.h src/apps.h src/stub.h src/util.h | build
	$(CC) $(OBJCFLAGS) -c -o $@ $<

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

# The command-line tool goes to /usr/local/bin, which is root-owned. Run
# `make install` first, then `sudo make install-cli`: the tool is then already
# built as you, with the stubs' icon path in your APPDIR rather than root's.
install-cli: $(BIN)
	install -d $(CLI_DIR)
	install -m 755 $(BIN) $(CLI_DIR)/appcleaner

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
# a scratch home directory, and the stub placeholder, built in a scratch
# directory. Touches no real data.
test-unit: $(TEST_OBJ) build/stub.o build/clean.o
	mkdir -p $(TEST_DIR)
	$(CC) $(CFLAGS) -o $(TEST_DIR)/orphan_test tests/unit/orphan_test.c $(TEST_OBJ)
	$(CC) $(CFLAGS) -o $(TEST_DIR)/stub_test tests/unit/stub_test.c build/stub.o build/clean.o build/apps.o build/util.o
	$(TEST_DIR)/orphan_test
	$(TEST_DIR)/stub_test

clean:
	rm -rf $(BUNDLE) build

.PHONY: all run install install-cli test test-build test-unit clean
