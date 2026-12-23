# classic_cursor — a program that puts the macOS 15 cursors back, and the
# login item that runs it.  Not an Ammonia tweak: it needs no sudo.

CC       ?= cc
CFLAGS   ?= -Os -Wall -Wextra
CAPE      = resources/macos_15_cursors.cape
LDFLAGS  += -Wl,-sectcreate,__DATA,cape,$(CAPE) -framework ApplicationServices -framework ImageIO -framework CoreFoundation
PREFIX   ?= $(HOME)/.local
SIGN_ID  ?= Apple Development
LABEL     = local.classic_cursor
AGENT     = $(HOME)/Library/LaunchAgents/$(LABEL).plist
DOMAIN    = gui/$(shell id -u)
PROGRAM   = build/classic_cursor

all: $(PROGRAM)

$(PROGRAM): src/classic_cursor.c $(CAPE) Makefile
	@mkdir -p build
	$(CC) $(CFLAGS) $(CPPFLAGS) -o $@ $< $(LDFLAGS)
	strip $@
	codesign -s "$(SIGN_ID)" -f -o runtime --timestamp=none $@

run: $(PROGRAM)
	./$(PROGRAM)

install: $(PROGRAM)
	mkdir -p $(PREFIX)/bin
	install -m 755 $(PROGRAM) $(PREFIX)/bin/classic_cursor

install-agent:
	mkdir -p $(dir $(AGENT))
	sed 's|@PREFIX@|$(PREFIX)|' resources/$(LABEL).plist.in > $(AGENT)
	@launchctl print $(DOMAIN)/$(LABEL) >/dev/null 2>&1 && launchctl bootout $(DOMAIN) $(AGENT) || true
	launchctl bootstrap $(DOMAIN) $(AGENT)

uninstall-agent:
	@launchctl print $(DOMAIN)/$(LABEL) >/dev/null 2>&1 && launchctl bootout $(DOMAIN) $(AGENT) || true
	rm -f $(AGENT)

uninstall: uninstall-agent
	rm -f $(PREFIX)/bin/classic_cursor

# It has no test: all it does is change the cursors of the whole session.
test:

clean:
	rm -rf build

.PHONY: all run install install-agent uninstall-agent uninstall test clean
