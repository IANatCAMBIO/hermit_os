# ClassicTitlebar — Ammonia tweak that restores classic title bars.  Building
# and installing are lib/make/tweak.mk's.

HERMIT_ROOT ?= $(abspath $(CURDIR)/../../..)
TWEAK      = ClassicTitlebar
SRC        = ClassicTitlebar.m
FRAMEWORKS = Cocoa QuartzCore
# Intel apps under Rosetta too.
ARCHS     ?= -arch arm64 -arch arm64e -arch x86_64
include $(HERMIT_ROOT)/lib/make/tweak.mk
