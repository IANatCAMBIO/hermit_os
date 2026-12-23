# ammonia — the loader that puts the tweaks into apps (upstream's project,
# with this repository's fixes; see README.md and NOTICE.md).  The work is in
# the scripts; these are the goals the other mods have.

.PHONY: all frida package install install-allowlist uninstall clean

CORE  = /private/var/ammonia/core
SUDO ?= sudo

all: fridagum.dylib
	sh compile.sh

frida fridagum.dylib:
	sh setup_frida.sh

# The package a first installation needs.
package: all
	sh package.sh

# Upgrade an installation.  It asks before restarting.
install: all
	$(SUDO) sh install.sh

# Replace the installed list of apps that get tweaks with this folder's.
install-allowlist:
	$(SUDO) install -o root -g wheel -m 644 ammonia.allowlist "$(CORE)/ammonia.allowlist"

uninstall:
	$(SUDO) sh uninstaller.sh

clean:
	rm -rf Build
