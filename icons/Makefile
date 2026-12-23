# The masters of the apps' icons, one <app>.png each, and each packed as
# <app>.icns.  `make` packs the ones whose picture is newer, with the recipe
# the apps use.  The apps do not build from this folder: they ship their own
# resources/app_icon.png (README.md).

HERMIT_ROOT ?= $(abspath $(CURDIR)/..)

all: $(patsubst %.png,%.icns,$(sort $(wildcard *.png)))

include $(HERMIT_ROOT)/lib/make/app_icon.mk

%.icns: %.png
	$(pack_icon)
	@rm -rf $(@:.icns=.iconset)

.PHONY: all
