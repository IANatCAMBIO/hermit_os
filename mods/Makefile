# mods — build, install and remove the set.
#
# Every folder has its own Makefile (the tweaks' on lib/make/tweak.mk), README
# and docs/; this file runs them in order.  ammonia, the loader the tweaks
# need, is built and installed by hand: it changes how the Mac starts.

# window_corners is built but not installed: the two macOS settings below do
# its work.  For anyone who wants it: make -C window_corners install.
TWEAKS    = classic_titlebar firefox_titlebar liquid_glass_off
INSTALLED = classic_cursor $(TWEAKS)
MODS      = $(INSTALLED) window_corners

# The radius of window corners, in points, for macOS's own (undocumented)
# settings.  Apps read them when they start.
CORNER_RADIUS   ?= 5
CORNER_SETTINGS  = NSConvolutionOverride1 NSConvolutionOverride2

.PHONY: all install install-corners install-whitelist uninstall test clean

all:
	@for d in $(MODS); do $(MAKE) -C $$d || exit 1; done

# Run as yourself: each tweak's install calls sudo for the steps that write
# into Ammonia's root-owned folder, so no build product ends up root's.
# `make install SUDO=` when already root.
install: install-corners
	@for d in $(INSTALLED); do $(MAKE) -C $$d install || exit 1; done

install-corners:
	@for s in $(CORNER_SETTINGS); do defaults write -g $$s -float $(CORNER_RADIUS) || exit 1; done
	@echo "Window corners set to $(CORNER_RADIUS) points; relaunch apps to see it"

# Replace the installed whitelists with this repository's.  `install` keeps
# one that is there.
install-whitelist:
	@for d in $(TWEAKS); do $(MAKE) -C $$d install-whitelist || exit 1; done

uninstall:
	@for s in $(CORNER_SETTINGS); do defaults delete -g $$s 2>/dev/null; done; true
	@for d in $(MODS); do $(MAKE) -C $$d uninstall || exit 1; done

test:
	@failed=""; for d in $(MODS); do $(MAKE) -C $$d test || failed="$$failed $$d"; done; \
	if [ -n "$$failed" ]; then echo "failed:$$failed"; exit 1; fi

clean:
	@for d in $(MODS); do $(MAKE) -C $$d clean || exit 1; done
