# window_corners — Ammonia tweak that gives every rounded window a fixed
# radius.  Building and installing are lib/make/tweak.mk's.

HERMIT_ROOT ?= $(abspath $(CURDIR)/../../..)
TWEAK   = window_corners
LIST    = blacklist
# In points; 0 for square corners.  The same radius the parent folder sets
# through macOS's own settings.
RADIUS ?= 5
DEFS    = -DWINDOW_CORNER_RADIUS=$(RADIUS)
include $(HERMIT_ROOT)/lib/make/tweak.mk

# build/radius holds the radius of the last build.  When it changes it is
# rewritten (while the Makefile is read) and the dylib is backdated, which
# rebuilds it.
ifeq ($(filter clean,$(MAKECMDGOALS)),)
$(shell mkdir -p build && (echo '$(RADIUS)' | cmp -s - build/radius \
    || { echo '$(RADIUS)' > build/radius; [ -f $(DYLIB) ] && touch -t 200001010000 $(DYLIB); true; }))
endif
$(DYLIB): build/radius

# Relaunch Finder, the one app that is always running, to show the result.
run:
	killall Finder
