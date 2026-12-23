# Markdown Preview — a viewer for Markdown files.  See docs/BUILD.md.
# Building, signing and installing are lib/make/app.mk's.

HERMIT_ROOT ?= $(abspath $(CURDIR)/../..)
APP_NAME    = Markdown Preview
BUNDLE_NAME = MarkdownPreview
FRAMEWORKS  = Cocoa WebKit UniformTypeIdentifiers
BUILD_CHECK = cd $(RSRC) && test -f viewer.html -a -f viewer.js -a -f vendor/marked.js -a -f vendor/mermaid.js
SHARED_UI   = shared_menus shared_ui shared_tool_panel
include $(HERMIT_ROOT)/lib/make/app.mk

OBJS = $(call objects,$(wildcard src/*.m)) $(SHARED_UI_OBJS)

$(APP_BIN): $(OBJS)

# Page and scripts the app loads from Contents/Resources.  Each library
# under vendor/ (vendor/README.md) is vendor/<lib>/<lib>.js plus its
# LICENSE; the bundle holds them as vendor/<lib>.js and vendor/LICENSE.<lib>,
# where viewer.html loads the scripts.
VIEWER      = resources/viewer.html resources/viewer.js
VENDOR_LIBS = marked mermaid
VENDOR      = $(foreach l,$(VENDOR_LIBS),vendor/$(l)/$(l).js vendor/$(l)/LICENSE)

# copy_viewer: put them all in the Resources folder $(1).
define copy_viewer
	@mkdir -p $(1)/vendor && cp -X $(VIEWER) $(1)/
	@for l in $(VENDOR_LIBS); do \
	    cp -X vendor/$$l/$$l.js $(1)/vendor/ && \
	    cp -X vendor/$$l/LICENSE $(1)/vendor/LICENSE.$$l || exit 1; \
	done
endef

$(BUNDLE): $(APP_BIN) $(BUNDLE_DEPS) $(VIEWER) $(VENDOR)
	$(begin_bundle)
	$(call copy_viewer,$(RSRC))
	$(end_bundle)

run: all
	@open $(BUNDLE)

# The app is a thin shell around bundled scripts, so there is no engine to
# unit-test and no features beyond what the UI check covers.
test-unit:
	@echo "test-unit: nothing to test yet"

test-features:
	@echo "test-features: no feature tests yet"

# test-ui: tests/ui/ui_check.m shows a hostile document in the real window,
# from a throwaway bundle under build/ holding the viewer as the app does.
UI_CHECK = build/ui_check.app/Contents

$(UI_CHECK)/MacOS/ui_check: tests/ui/ui_check.m $(CHECK_H) $(filter-out build/main.o,$(OBJS)) $(VIEWER) $(VENDOR) $(MAKEFILES_USED) | build
	@rm -rf build/ui_check.app && mkdir -p $(@D)
	$(call copy_viewer,$(UI_CHECK)/Resources)
	$(CC) $(MFLAGS) $(TEST_FLAGS) $(LDFLAGS) -o $@ $< $(filter %.o,$^) $(LDLIBS)

test-ui: $(UI_CHECK)/MacOS/ui_check
	$<
	@echo "test-ui: ok"
