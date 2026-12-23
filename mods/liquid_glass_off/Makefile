# liquid_glass_off — Ammonia tweak that turns Liquid Glass off per process.
# Building and installing are lib/make/tweak.mk's.

HERMIT_ROOT ?= $(abspath $(CURDIR)/../..)
TWEAK      = liquid_glass_off
# It resolves everything at load time.
FRAMEWORKS =
include $(HERMIT_ROOT)/lib/make/tweak.mk

PROBE = build/solarium_probe

all: $(PROBE)

$(PROBE): tools/solarium_probe.c $(MAKEFILES_USED) | build
	$(CC) $(CFLAGS) -o $@ $<

# Show the Liquid Glass state of a fresh process with and without the tweak.
run: all
	@echo "== without tweak"; ./$(PROBE)
	@echo "== with tweak";    ./$(PROBE) ./$(DYLIB)

# Fail unless the tweak flips every probe from ON to OFF.
test: all
	./$(PROBE) | grep -q ON
	./$(PROBE) ./$(DYLIB)
	! ./$(PROBE) ./$(DYLIB) | grep -q ON
