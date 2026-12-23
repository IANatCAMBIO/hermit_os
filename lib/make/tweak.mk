# =============================================================================
# tweak.mk — building and installing one Ammonia tweak: a dylib and the list
# of processes it goes into (or stays out of).  A tweak's own Makefile names
# it and has only the goals that are its alone.
#
#   HERMIT_ROOT ?= $(abspath $(CURDIR)/../..)
#   TWEAK = firefox_titlebar
#   include $(HERMIT_ROOT)/lib/make/tweak.mk
#
# Set before the include:
#   TWEAK       the dylib's name, without .dylib
#   SRC         its source                         (default src/$(TWEAK).c)
#   LIST        whitelist or blacklist             (default whitelist);
#               the list is resources/$(TWEAK).dylib.$(LIST)
#   FORMER      the name it was once installed under, to be replaced
#   FRAMEWORKS  the frameworks it links            (default AppKit)
#   DEFS        more compiler flags
#   ARCHS       the architectures                  (default arm64 and arm64e)
# `make install SUDO=` skips sudo, when already root.
#
# Goals: all install install-whitelist (or install-blacklist) uninstall test
# clean.  `test` runs tests/unit/$(TWEAK)_test.m where there is one: a small
# program that loads the dylib and looks at windows of its own.
# =============================================================================

.DEFAULT_GOAL := all

SRC        ?= src/$(TWEAK).c
LIST       ?= whitelist
FRAMEWORKS ?= AppKit
ARCHS      ?= -arch arm64 -arch arm64e
TWEAK_DIR  ?= /private/var/ammonia/core/tweaks
SUDO       ?= sudo
CC          = clang
CFLAGS      = -O2 -Wall -Wextra $(DEFS)
MFLAGS      = $(CFLAGS) -fobjc-arc -Wno-unused-parameter
ifeq ($(TWEAK),)
$(error TWEAK is not set)
endif
DYLIB       = build/$(TWEAK).dylib
SIDECAR     = $(TWEAK).dylib.$(LIST)
UNIT_TEST   = $(wildcard tests/unit/$(TWEAK)_test.m)
MAKEFILES_USED = Makefile $(HERMIT_ROOT)/lib/make/tweak.mk

.PHONY: all run install install-$(LIST) uninstall test clean

all: $(DYLIB)

build:
	@mkdir -p build

# Linking AppKit makes dyld load it before the tweak's constructor runs,
# which matters in apps whose main executable loads it late (Firefox).
#
# The linker's own ad-hoc signature is kept: signing again with codesign
# gives a form that macOS refuses at dlopen time in some hardened processes
# (Slack was killed with "Invalid Page").
$(DYLIB): $(SRC) $(MAKEFILES_USED) | build
	$(CC) $(if $(filter %.m,$(SRC)),$(MFLAGS),$(CFLAGS) $(if $(FRAMEWORKS),-lobjc)) $(ARCHS) -dynamiclib \
	    $(addprefix -framework ,$(FRAMEWORKS)) -install_name @rpath/$(TWEAK).dylib -o $@ $<

# put: install the file $(1) as $(2) in the tweak folder, with mode $(3).
# Written under a new name and renamed in, never over the old file: the
# kernel keeps a file's signature by inode, so an app that has the old one
# mapped keeps a valid copy, and the next to load it gets the new one's.
define put
	$(SUDO) install -o root -g wheel -m $(3) $(1) "$(TWEAK_DIR)/$(2).new"
	$(SUDO) mv -f "$(TWEAK_DIR)/$(2).new" "$(TWEAK_DIR)/$(2)"
endef

# A list that is already installed is kept, so edits made to it there
# survive a reinstall of the tweak; install-whitelist (install-blacklist)
# replaces it with this folder's.
#
# A former name goes first, its list (with any edits) kept under the new one:
# two copies of a tweak in one process would each replace the same methods.
install: $(DYLIB)
	$(SUDO) mkdir -p "$(TWEAK_DIR)"
ifneq ($(FORMER),)
	@if [ -f "$(TWEAK_DIR)/$(FORMER).dylib.$(LIST)" ] && [ ! -f "$(TWEAK_DIR)/$(SIDECAR)" ]; then \
	    $(SUDO) mv "$(TWEAK_DIR)/$(FORMER).dylib.$(LIST)" "$(TWEAK_DIR)/$(SIDECAR)"; \
	fi
	$(SUDO) rm -f "$(TWEAK_DIR)/$(FORMER).dylib" "$(TWEAK_DIR)/$(FORMER).dylib.$(LIST)"
endif
	$(call put,$(DYLIB),$(TWEAK).dylib,755)
	@if [ -f "$(TWEAK_DIR)/$(SIDECAR)" ]; then \
	    echo "Kept the installed $(LIST): $(TWEAK_DIR)/$(SIDECAR)"; \
	else \
	    $(MAKE) install-$(LIST); \
	fi
	@echo "Installed $(TWEAK); relaunch the apps it applies to"

install-$(LIST):
	$(call put,resources/$(SIDECAR),$(SIDECAR),644)

uninstall:
	$(SUDO) rm -f $(foreach n,$(TWEAK) $(FORMER),"$(TWEAK_DIR)/$(n).dylib" "$(TWEAK_DIR)/$(n).dylib.$(LIST)")
	@echo "Removed $(TWEAK); relaunch the apps it applied to"

ifneq ($(UNIT_TEST),)
test: build/unit_test $(DYLIB)
	./build/unit_test ./$(DYLIB)

build/unit_test: $(UNIT_TEST) $(HERMIT_ROOT)/lib/test/test_check.h $(MAKEFILES_USED) | build
	$(CC) $(MFLAGS) -I$(HERMIT_ROOT)/lib/test -framework Cocoa -o $@ $<
endif

clean:
	@rm -rf build
