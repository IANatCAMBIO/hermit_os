# firefox_titlebar — Ammonia tweak that centers the titlebar text in Firefox.
# Building and installing are lib/make/tweak.mk's.

HERMIT_ROOT ?= $(abspath $(CURDIR)/../../..)
TWEAK = firefox_titlebar
include $(HERMIT_ROOT)/lib/make/tweak.mk

# Relaunch Firefox so it picks up (or drops) the installed tweak.
run:
	-osascript -e 'tell application "Firefox" to quit'
	while pgrep -xq firefox; do sleep 0.2; done
	open -a Firefox
