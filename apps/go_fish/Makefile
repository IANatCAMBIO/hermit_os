# go_fish — window switcher and Dock tools.  See docs/BUILD.md.  Building,
# signing and installing are lib/make/app.mk's.
#
#   make cert     once: a signing certificate of its own, so the
#                 Accessibility grant survives rebuilds

HERMIT_ROOT ?= $(abspath $(CURDIR)/../..)
IDENT      = GO_FISH
FRAMEWORKS = Cocoa UniformTypeIdentifiers Carbon ApplicationServices CoreGraphics CoreServices
SHARED_UI  = shared_ui shared_tool_panel shared_settings
# The certificate `make cert` makes.  The grants are tied to it, so it goes
# before any other the keychain holds.
SIGN_AS    = go_fish Dev
include $(HERMIT_ROOT)/lib/make/app.mk

# Window capture and activation still go through calls macOS has since
# deprecated.
MFLAGS += -Wno-deprecated-declarations

$(APP_BIN): $(call objects,$(wildcard src/*.m)) $(SHARED_UI_OBJS)

# The PNGs the code loads by name: app_icon.png for the menu-bar hook,
# maui.png for About.
IMAGES = resources/app_icon.png resources/maui.png

$(BUNDLE): $(APP_BIN) $(BUNDLE_DEPS) $(IMAGES)
	$(begin_bundle)
	@cp $(IMAGES) $(RSRC)/
	$(end_bundle)

run: all
	@open $(BUNDLE)

# Create a stable self-signed code-signing certificate in the login keychain.
# Run once: after this, Accessibility permissions survive every rebuild.
# On first use codesign may show "wants to use keychain" — click Always Allow.
.PHONY: cert
cert:
	@if security find-identity -v -p codesigning 2>/dev/null | grep -q '"$(SIGN_AS)"'; then \
		echo "Certificate '$(SIGN_AS)' already exists — nothing to do."; \
	else \
		echo "Creating local code-signing certificate '$(SIGN_AS)'..."; \
		T=$$(mktemp -d); \
		printf '[req]\ndistinguished_name=dn\nx509_extensions=ext\nprompt=no\n[dn]\nCN=$(SIGN_AS)\n[ext]\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=critical,codeSigning\n' > $$T/cfg; \
		openssl req -new -x509 -newkey rsa:2048 -nodes \
			-keyout $$T/key.pem -out $$T/cert.pem \
			-days 3650 -config $$T/cfg 2>/dev/null; \
		openssl pkcs12 -export \
			-inkey $$T/key.pem -in $$T/cert.pem \
			-out $$T/cert.p12 -passout pass:gofish \
			-keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1 2>/dev/null; \
		security import $$T/cert.p12 \
			-k ~/Library/Keychains/login.keychain-db \
			-P 'gofish' -T /usr/bin/codesign; \
		security add-trusted-cert -r trustRoot -p codeSign \
			-k ~/Library/Keychains/login.keychain-db $$T/cert.pem; \
		rm -rf $$T; \
		echo "Done. Rebuild the app to use it."; \
	fi

# Switcher state-machine tests.  Links the real src/switcher.m against stub
# gf_* backend functions (tests/unit/switcher_test.m), so no AX permission, no
# window server, and no UI are involved.
test-unit: build/switcher_test
	build/switcher_test
	@echo "test-unit: ok"

build/switcher_test: tests/unit/switcher_test.m $(CHECK_H) build/switcher.o $(MAKEFILES_USED) | build
	$(CC) $(MFLAGS) $(TEST_FLAGS) $(LDFLAGS) -framework Foundation -o $@ $< build/switcher.o
