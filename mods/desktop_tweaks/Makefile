# desktop_tweaks — build, install and remove the Ammonia tweaks in this repo.
#
# Every subdirectory is self-contained and carries its own Makefile, README
# and build notes. This file only delegates to them, so the whole set can be
# built or installed from one place without duplicating any build logic.

# Tweaks that inject only into the processes their .whitelist names, and the
# one that injects everywhere except the processes its .blacklist names.
WHITELISTED = classic_titlebar firefox_titlebar liquid_glass_off
BLACKLISTED = window_corners
TWEAKS      = $(WHITELISTED) $(BLACKLISTED)

# liquid_glass_off is the only subdirectory with a test target.
TESTABLE    = liquid_glass_off

.PHONY: all install install-whitelist install-blacklist uninstall test clean $(TWEAKS)

# Build every tweak. Both this and `install` run as yourself; install invokes
# sudo only for the steps that write into Ammonia's root-owned tweak
# directory, so the build products are never left owned by root.
all: $(TWEAKS)

$(TWEAKS):
	$(MAKE) -C $@

# Each subdirectory's install target invokes sudo itself, so this runs as
# yourself and prompts once sudo's timestamp expires. Override with
# `make install SUDO=` when already root.
install:
	@for d in $(TWEAKS); do $(MAKE) -C $$d install || exit 1; done

# Replace the installed whitelists or blacklists with this repo's copies.
# `install` leaves an existing list alone, so these push list changes out.
install-whitelist:
	@for d in $(WHITELISTED); do $(MAKE) -C $$d install-whitelist || exit 1; done

install-blacklist:
	@for d in $(BLACKLISTED); do $(MAKE) -C $$d install-blacklist || exit 1; done

uninstall:
	@for d in $(TWEAKS); do $(MAKE) -C $$d uninstall || exit 1; done

test:
	@for d in $(TESTABLE); do $(MAKE) -C $$d test || exit 1; done

clean:
	@for d in $(TWEAKS); do $(MAKE) -C $$d clean || exit 1; done
