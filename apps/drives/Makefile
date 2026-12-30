# Drives — Google Drive as folders on the Mac.  See docs/BUILD.md.
# Building, signing and installing are lib/make/app.mk's; the File Provider
# extension inside the app is built and signed here.

HERMIT_ROOT ?= $(abspath $(CURDIR)/../..)
IDENT       = DRIVES
FRAMEWORKS  = Cocoa FileProvider Security ServiceManagement UniformTypeIdentifiers UserNotifications
SHARED_UI   = shared_ui shared_tool_panel shared_settings shared_commands shared_menus shared_subprocess \
              shared_list_pane shared_menu_bar shared_notice
BUILD_CHECK = codesign --verify --strict $(EXT_BUNDLE) && plutil -lint $(EXT_CONTENTS)/Info.plist >/dev/null
include $(HERMIT_ROOT)/lib/make/app.mk

# ── Sources ───────────────────────────────────────────────────────────────
# What the extension is made of: its own files, and those the app has too.
EXT_OWN    = $(wildcard src/provider_extension.m src/provider_enumerators.m src/provider_mount.m \
                        src/provider_item.m src/provider_error.m src/provider_health.m src/package.m \
                        src/folder_cache.m)
EXT_SHARED = src/credentials.m src/drive_client.m src/drive_file.m src/google_session.m src/mount_ident.m

EXT_OBJS = $(call objects,$(EXT_OWN) $(EXT_SHARED))
OBJS     = $(call objects,$(filter-out $(EXT_OWN),$(wildcard src/*.m src/*.c))) $(SHARED_UI_OBJS)
# What the tests link: all of both but main().
APP_OBJS = $(filter-out build/main.o,$(OBJS)) $(call objects,$(EXT_OWN))

$(APP_BIN): $(OBJS)

# ── The extension ─────────────────────────────────────────────────────────
EXT_NAME     := $(call ident,DRIVES_EXTENSION_NAME)
EXT_ID       := $(call ident,DRIVES_EXTENSION_ID)
EXT_BUNDLE    = $(CONTENTS)/PlugIns/$(EXT_NAME).appex
EXT_CONTENTS  = $(EXT_BUNDLE)/Contents
EXT_LIBS      = $(addprefix -framework ,Foundation FileProvider Security UniformTypeIdentifiers)
# The pictures of Google's documents.
DOC_ICONS     = $(addprefix resources/,docs.png sheets.png slides.png draw.png forms.png)

# An extension has no main() of its own: Foundation's is where it starts.
build/$(EXT_NAME): $(EXT_OBJS)
	$(CC) $(LDFLAGS) -fapplication-extension -Wl,-e,_NSExtensionMain -Wl,-no_adhoc_codesign -o $@ $^ $(EXT_LIBS)

# The extension's bundle, signed before the app that holds it.
define extension_bundle
	@rm -rf $(EXT_BUNDLE) && mkdir -p $(EXT_CONTENTS)/MacOS $(EXT_CONTENTS)/Resources
	@cp build/$(EXT_NAME) $(EXT_CONTENTS)/MacOS/
	@cp $(DOC_ICONS) $(EXT_CONTENTS)/Resources/
	@cp resources/extension_info.plist $(EXT_CONTENTS)/Info.plist
	@set -e; stamp() { plutil -replace "$$1" -string "$$2" $(EXT_CONTENTS)/Info.plist; }; \
	stamp CFBundleName "$(APP_NAME)"; \
	stamp CFBundleDisplayName "$(APP_NAME)"; \
	stamp CFBundleExecutable "$(EXT_NAME)"; \
	stamp CFBundleIdentifier "$(EXT_ID)"; \
	stamp CFBundleShortVersionString "$(VERSION)"; \
	stamp CFBundleVersion "$(VERSION)"; \
	stamp LSMinimumSystemVersion "$(MIN_MACOS)"
	@codesign --force --options runtime --entitlements resources/extension.entitlements \
	    --sign "$(CODESIGN_IDENTITY)" $(EXT_BUNDLE) 2>build/codesign.log \
	    || { cat build/codesign.log >&2; exit 1; }
endef

MENU_BAR_ICON = resources/menu_bar_icon.png

# ── Bundle ────────────────────────────────────────────────────────────────
$(BUNDLE): $(APP_BIN) build/$(EXT_NAME) resources/extension_info.plist resources/extension.entitlements \
           $(DOC_ICONS) $(MENU_BAR_ICON) $(BUNDLE_DEPS)
	$(begin_bundle)
	@cp $(MENU_BAR_ICON) $(RSRC)/
	$(extension_bundle)
	$(end_bundle)

run: all
	@open $(BUNDLE)

# Draw the icon again: make icon
include $(HERMIT_ROOT)/lib/make/draw_icon.mk

# And the menu bar's, the cask alone.
.PHONY: menu-bar-icon
icon: menu-bar-icon
menu-bar-icon: build/draw_icon
	build/draw_icon 128 $(MENU_BAR_ICON) cask

# ── Tests ─────────────────────────────────────────────────────────────────
# None signs in, talks to Google or mounts anything: a stand-in answers for
# Google Drive and another for macOS (tests/fakes.h), and each test has a
# home folder of its own under dev/test.
TEST_ENV = HOME="$(TEST_HOME)" CFFIXED_USER_HOME="$(TEST_HOME)"

UNIT_BINS    = $(patsubst tests/unit/%.m,build/%,$(wildcard tests/unit/*_test.m))
FEATURE_BINS = $(patsubst tests/features/%.m,build/%,$(wildcard tests/features/*_test.m))
UI_CHECK     = build/ui_check
TEST_DEPS    = $(CHECK_H) tests/fakes.h $(APP_OBJS) $(MAKEFILES_USED)

define link_test
	$(CC) $(MFLAGS) $(TEST_FLAGS) $(LDFLAGS) -o $@ $< $(APP_OBJS) $(LDLIBS)
endef

$(UNIT_BINS): build/%: tests/unit/%.m $(TEST_DEPS) | build
	$(link_test)

$(FEATURE_BINS): build/%: tests/features/%.m $(TEST_DEPS) | build
	$(link_test)

# It finds the icons beside itself, in build/.
$(UI_CHECK): tests/ui/ui_check.m $(TEST_DEPS) $(ICON) $(MENU_BAR_ICON) | build
	@cp $(MENU_BAR_ICON) build/
	$(link_test)

test-unit: $(UNIT_BINS)
	$(call run_tests,$(UNIT_BINS))
	@echo "test-unit: ok"

test-features: $(FEATURE_BINS)
	$(call run_tests,$(FEATURE_BINS))
	@echo "test-features: ok"

# The windows built in-process, with light and dark snapshots in dev/snapshots.
test-ui: $(UI_CHECK)
	@rm -rf dev/snapshots && mkdir -p dev/snapshots
	$(call run_tests,$(UI_CHECK),$(CURDIR)/dev/snapshots)
	@echo "test-ui: ok"
