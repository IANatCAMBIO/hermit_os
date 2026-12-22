APP      = MarkdownPreview
BUNDLE   = $(APP).app
CONTENTS = $(BUNDLE)/Contents
MACOS    = $(CONTENTS)/MacOS
RSRC     = $(CONTENTS)/Resources

CC       = clang

# The version shown in the About panel; edit VERSION to change it.
VERSION := $(strip $(shell cat VERSION))

# Code-signing identity: the first "Apple Development" identity in the
# keychain, else ad hoc. Override with
#   make CODESIGN_IDENTITY="…"   (list: security find-identity -v -p codesigning)
# Goals that do not build the bundle skip the keychain query.
SIGNING_GOALS := $(if $(MAKECMDGOALS),$(filter-out clean test test-unit test-features test-ui,$(MAKECMDGOALS)),all)
ifneq ($(SIGNING_GOALS),)
ifeq ($(origin CODESIGN_IDENTITY),undefined)
CODESIGN_IDENTITY := $(or $(shell security find-identity -v -p codesigning 2>/dev/null \
    | sed -n 's/.*"\(Apple Development: [^"]*\)".*/\1/p' | head -n 1),-)
endif

# build/codesign.id records the signing identity; when it changes the bundle
# is backdated so it is re-signed.
$(shell mkdir -p build && (echo '$(CODESIGN_IDENTITY)' | cmp -s - build/codesign.id \
    || { echo '$(CODESIGN_IDENTITY)' > build/codesign.id; \
         [ -d $(BUNDLE) ] && touch -t 200001010000 $(BUNDLE); true; }))
endif

# -Werror=unguarded-availability: calling an API newer than the deployment
# target without an @available check is a build error.
# -MMD -MP: header-dependency files, so editing a header rebuilds its users.
CFLAGS   = -fobjc-arc -O2 -Wall -Wextra -Werror=unguarded-availability \
           -mmacosx-version-min=14.0 -I src -MMD -MP
LDFLAGS  = -framework Cocoa -framework WebKit -framework UniformTypeIdentifiers
SRCS     = $(wildcard src/*.m)
OBJS     = $(patsubst src/%.m,build/%.o,$(SRCS))
DEPS     = $(OBJS:.o=.d)

# Page and scripts the app loads from Contents/Resources.  Each library
# under vendor/ (vendor/README.md) is vendor/<lib>/<lib>.js plus its
# LICENSE; the bundle holds them as vendor/<lib>.js and vendor/LICENSE.<lib>,
# where viewer.html loads the scripts.
VIEWER      = resources/viewer.html resources/viewer.js
VENDOR_LIBS = marked mermaid
VENDOR      = $(foreach l,$(VENDOR_LIBS),vendor/$(l)/$(l).js vendor/$(l)/LICENSE)

.PHONY: all run install clean test test-build test-unit test-features test-ui

all: $(BUNDLE)

# The app icon (Info.plist CFBundleIconFile) is built from
# resources/app_icon.png by the shared recipe into $(ICON).
HERMIT_ROOT ?= $(abspath $(CURDIR)/../..)
include $(HERMIT_ROOT)/lib/make/app_icon.mk

$(BUNDLE): $(MACOS)/$(APP) resources/Info.plist VERSION $(VIEWER) $(VENDOR) $(ICON)
	@rm -rf $(RSRC) && mkdir -p $(RSRC)/vendor  # fresh, so removed files do not linger
	@cp resources/Info.plist $(CONTENTS)/Info.plist
	@plutil -replace CFBundleExecutable -string "$(APP)" $(CONTENTS)/Info.plist
	@plutil -replace CFBundleShortVersionString -string "$(VERSION)" $(CONTENTS)/Info.plist
	@plutil -replace CFBundleVersion -string "$(VERSION)" $(CONTENTS)/Info.plist
	@cp -X $(VIEWER) $(ICON) $(RSRC)/
	@for l in $(VENDOR_LIBS); do \
	    cp -X vendor/$$l/$$l.js $(RSRC)/vendor/ && \
	    cp -X vendor/$$l/LICENSE $(RSRC)/vendor/LICENSE.$$l || exit 1; \
	done
	@codesign --force --sign "$(CODESIGN_IDENTITY)" $(BUNDLE)
	@touch $(BUNDLE)  # codesign rewrites the binary; keep the bundle newer than it

$(MACOS)/$(APP): $(OBJS)
	@mkdir -p $(MACOS)
	$(CC) $(LDFLAGS) -o $@ $^

# Objects also depend on the Makefile so flag changes rebuild everything.
build/%.o: src/%.m Makefile | build
	$(CC) $(CFLAGS) -c -o $@ $<

-include $(DEPS)

build:
	@mkdir -p build

run: all
	@open $(BUNDLE)

# Per-user install: no sudo. The old bundle is removed first because `cp -r`
# into an existing bundle directory would nest the new one inside it. A
# running copy is stopped (SIGTERM, SIGKILL after 5 s) and reopened after.
INSTALL_DIR   = $(HOME)/Applications
INSTALLED_BIN = $(INSTALL_DIR)/$(BUNDLE)/Contents/MacOS/$(APP)

install: all
	@mkdir -p "$(INSTALL_DIR)"
	@running=0; \
	if pgrep -qxf "$(INSTALLED_BIN)"; then \
	    running=1; \
	    pkill -TERM -xf "$(INSTALLED_BIN)"; \
	    for i in 1 2 3 4 5 6 7 8 9 10; do \
	        pgrep -qxf "$(INSTALLED_BIN)" || break; sleep 0.5; \
	    done; \
	    pkill -KILL -xf "$(INSTALLED_BIN)" 2>/dev/null; \
	    echo "Stopped the running Markdown Preview"; \
	fi; \
	rm -rf "$(INSTALL_DIR)/$(BUNDLE)" && \
	cp -R $(BUNDLE) "$(INSTALL_DIR)/$(BUNDLE)" && \
	echo "Installed to $(INSTALL_DIR)/$(BUNDLE)" && \
	if [ $$running = 1 ]; then open "$(INSTALL_DIR)/$(BUNDLE)" && echo "Reopened Markdown Preview"; fi

# ── Release checks ───────────────────────────────────────────────────────
# Not dependencies of all/run/install: they run only when asked for.
test: test-build test-unit test-features test-ui
	@echo "all release checks passed"

# test-build: a from-scratch build has zero warnings, and the bundle is
# sound (valid Info.plist, executable present, signature verifies).
BUILD_LOG = build/build.log

test-build:
	@$(MAKE) clean
	@mkdir -p build
	@$(MAKE) all > $(BUILD_LOG) 2>&1 || { cat $(BUILD_LOG); exit 1; }
	@! grep -q 'warning:' $(BUILD_LOG) || { grep 'warning:' $(BUILD_LOG); echo "test-build: warnings"; exit 1; }
	@plutil -lint $(CONTENTS)/Info.plist >/dev/null
	@test -x $(MACOS)/$(APP)
	@test -f $(RSRC)/viewer.html && test -f $(RSRC)/viewer.js && test -f $(RSRC)/vendor/marked.js && test -f $(RSRC)/vendor/mermaid.js
	@codesign --verify --strict $(BUNDLE)
	@echo "test-build: ok"

# The app is a thin shell around bundled scripts, so there is no engine to
# unit-test and no features beyond what the UI check covers.
test-unit:
	@echo "test-unit: nothing to test yet"

test-features:
	@echo "test-features: no feature tests yet"

# test-ui: tests/ui/ui_check.m shows a hostile document in the real window,
# from a throwaway bundle under build/ holding the viewer as the app does.
UI_CHECK_APP = build/ui_check.app/Contents
UI_CHECK_BIN = $(UI_CHECK_APP)/MacOS/ui_check
UI_OBJS      = $(filter-out build/main.o,$(OBJS))

$(UI_CHECK_BIN): tests/ui/ui_check.m $(UI_OBJS) $(VIEWER) $(VENDOR) Makefile | build
	@rm -rf build/ui_check.app && mkdir -p $(UI_CHECK_APP)/MacOS $(UI_CHECK_APP)/Resources/vendor
	@cp $(VIEWER) $(UI_CHECK_APP)/Resources/
	@for l in $(VENDOR_LIBS); do cp vendor/$$l/$$l.js $(UI_CHECK_APP)/Resources/vendor/ || exit 1; done
	$(CC) $(CFLAGS) $(LDFLAGS) -o $@ $< $(UI_OBJS)

test-ui: $(UI_CHECK_BIN)
	./$(UI_CHECK_BIN)
	@echo "test-ui: ok"

clean:
	@rm -rf build $(BUNDLE)
