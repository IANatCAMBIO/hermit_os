# window_corners — Ammonia tweak that gives every rounded window a fixed radius.

# 12 is the radius AppKit's own pre-Tahoe path reports for regular windows,
# i.e. what document and app windows had on macOS Sequoia.
RADIUS    ?= 12
TWEAK      = window_corners
DYLIB      = $(TWEAK).dylib
BLACKLIST  = $(DYLIB).blacklist
TWEAK_DIR ?= /private/var/ammonia/core/tweaks
SUDO      ?= sudo
CC         = clang
CFLAGS     = -Wall -Wextra -O2 -DWINDOW_CORNER_RADIUS=$(RADIUS)
ARCHS     ?= -arch arm64 -arch arm64e
STAMP      = .radius

.PHONY: all run install install-blacklist uninstall clean FORCE

all: $(DYLIB)

# Linking AppKit makes dyld map it before this library's constructor runs, so
# the NSThemeFrame class exists even in apps whose main executable loads AppKit
# late. The linker's own adhoc,linker-signed signature is kept as-is; a
# tool-signed form is rejected at dlopen time in some hardened processes.
$(DYLIB): $(TWEAK).c Makefile
	$(CC) $(CFLAGS) $(ARCHS) -dynamiclib -lobjc -framework AppKit -o $@ $<
	@echo "$(RADIUS)" > $(STAMP)

# The stamp records the radius the dylib was last built with. When it differs
# from this run's RADIUS the dylib is rebuilt regardless of timestamps.
ifneq ($(shell cat $(STAMP) 2>/dev/null),$(RADIUS))
$(DYLIB): FORCE
endif

# Relaunch Finder, the one app that is always running, to show the result.
run:
	killall Finder

# Copy the tweak into Ammonia's tweak directory, and the process blacklist
# only if none is installed yet. The dylib is written under a new name and
# renamed in, so apps that already have the old file mapped keep a valid
# signature until they relaunch.
install: $(DYLIB)
	$(SUDO) mkdir -p "$(TWEAK_DIR)"
	$(SUDO) install -o root -g wheel -m 755 $(DYLIB) "$(TWEAK_DIR)/$(DYLIB).new"
	$(SUDO) mv -f "$(TWEAK_DIR)/$(DYLIB).new" "$(TWEAK_DIR)/$(DYLIB)"
	@if [ -f "$(TWEAK_DIR)/$(BLACKLIST)" ]; then \
		echo "Keeping existing $(TWEAK_DIR)/$(BLACKLIST)"; \
	else \
		$(SUDO) install -o root -g wheel -m 644 $(BLACKLIST) "$(TWEAK_DIR)/$(BLACKLIST)"; \
		echo "Installed default $(TWEAK_DIR)/$(BLACKLIST)"; \
	fi
	@echo "installed; relaunch apps (or log out and in) to pick it up"

# `install` never overwrites a blacklist that is already in place, so that
# blacklist edits made directly in the tweak directory survive a reinstall.
# This target is the deliberate override: it replaces the installed blacklist
# with this repo's copy.
install-blacklist:
	$(SUDO) install -o root -g wheel -m 644 $(BLACKLIST) "$(TWEAK_DIR)/$(BLACKLIST).new"
	$(SUDO) mv -f "$(TWEAK_DIR)/$(BLACKLIST).new" "$(TWEAK_DIR)/$(BLACKLIST)"
	@echo "blacklist replaced; relaunch the affected apps"

uninstall:
	$(SUDO) rm -f "$(TWEAK_DIR)/$(DYLIB)" "$(TWEAK_DIR)/$(BLACKLIST)"
	@echo "removed; relaunch apps (or log out and in) to drop it"

clean:
	rm -f $(DYLIB) $(STAMP)
