# Audit — watches what System Integrity Protection no longer does.  See
# docs/BUILD.md.
#
#   make cert              once: the certificate the app and helper are signed with
#   make                   build Audit.app, and the helper in build/
#   make run               build and open
#   make install           install the app to ~/Applications
#   make install-helper    install the helper, which runs as root (asks for sudo)
#   make uninstall-helper  remove it, its log and the key it trusts
#   make forget-key        have the helper trust the next key it is given
#   make test              release checks (never part of a build)
#
# Building, signing and installing the app are lib/make/app.mk's.

HERMIT_ROOT ?= $(abspath $(CURDIR)/../..)
IDENT         = AUDIT
FRAMEWORKS    = Cocoa LocalAuthentication Security ServiceManagement UniformTypeIdentifiers UserNotifications
PKGS          = sqlite3
STATIC_SQLITE = 1
SHARED_UI     = shared_ui shared_tool_panel shared_settings shared_commands shared_menus shared_list_pane \
                shared_menu_bar shared_subprocess shared_claude shared_progress shared_notice
# macOS kills a program with the helper's entitlement that an Apple
# Development certificate signed without a provisioning profile.
SIGN_AS       = Audit Dev
SIGN_OWN_ONLY = 1
# code_hash: a program's, in the shell.  Signing again changes the file, not it.
code_hash     = $$(codesign -dvvv "$(1)" 2>&1 | sed -n 's/^CDHash=//p')
AFTER_INSTALL = [ "$(call code_hash,build/audit_helper)" = "$(call code_hash,$(HELPER_PATH))" ] || \
                echo "The helper installed is not this build's: run make install-helper"
BUILD_CHECK   = codesign --verify --strict build/audit_helper && plutil -lint build/helper.plist >/dev/null
include $(HERMIT_ROOT)/lib/make/app.mk
include $(HERMIT_ROOT)/lib/make/cert.mk

# ── Sources ───────────────────────────────────────────────────────────────
# The helper is the C in src/, the app the Objective-C.
HELPER_OBJS = $(call objects,$(wildcard src/*.c))
OBJS        = $(call objects,$(wildcard src/*.m)) $(SHARED_UI_OBJS) $(SHARED_DATA_OBJS)
# What the tests link: all but main().
APP_OBJS    = $(filter-out build/main.o,$(OBJS))

$(APP_BIN): $(OBJS)

MENU_BAR_ICON = resources/menu_bar_icon.png

# AuditHelperHash is how the app knows the helper of its own build (setup.m).
$(BUNDLE): $(APP_BIN) $(BUNDLE_DEPS) $(MENU_BAR_ICON) build/audit_helper
	$(begin_bundle)
	@cp $(MENU_BAR_ICON) $(RSRC)/
	@plutil -replace AuditHelperHash -string "$(call code_hash,build/audit_helper)" $(PLIST)
	$(end_bundle)

run: all
	@open $(BUNDLE)

# ── The helper ────────────────────────────────────────────────────────────
HELPER_ID   := $(call ident,AUDIT_HELPER_ID)
HELPER_PATH := $(call ident,AUDIT_HELPER_PATH)
HELPER_DIR  := $(call ident,AUDIT_HELPER_DIR)
HELPER_KEY  := $(call ident,AUDIT_KEY_FILE)
HELPER_JOB  := $(call ident,AUDIT_HELPER_JOB)

all: build/audit_helper build/helper.plist

build/audit_helper: $(HELPER_OBJS) resources/helper.entitlements build/codesign.id
	$(CC) -mmacosx-version-min=$(MIN_MACOS) -Wl,-no_adhoc_codesign -o $@ $(HELPER_OBJS) \
	    -lEndpointSecurity -lbsm -framework CoreFoundation -framework Security
	@codesign --force --options runtime --identifier $(HELPER_ID) --entitlements resources/helper.entitlements \
	    --sign "$(CODESIGN_IDENTITY)" $@ 2>build/codesign.log || { cat build/codesign.log >&2; rm -f $@; exit 1; }

build/helper.plist: resources/helper.plist src/identity.h $(MAKEFILES_USED) | build
	@cp $< $@
	@plutil -replace Label -string "$(HELPER_ID)" $@
	@plutil -replace ProgramArguments -json '["$(HELPER_PATH)"]' $@

# Installed where only root can write, not in the app: whatever could replace
# a program that runs as root would be root.  Stopping one takes launchd a
# moment, during which it does not start another.
.PHONY: install-helper uninstall-helper forget-key signed
install-helper: signed build/audit_helper build/helper.plist
	-@sudo launchctl bootout system/$(HELPER_ID) 2>/dev/null
	@[ -d "$(dir $(HELPER_PATH))" ] || sudo install -d -o root -g wheel -m 1755 "$(dir $(HELPER_PATH))"
	sudo install -o root -g wheel -m 755 build/audit_helper "$(HELPER_PATH)"
	sudo install -o root -g wheel -m 644 build/helper.plist "$(HELPER_JOB)"
	@for try in 1 2 3 4 5; do \
	    sudo launchctl bootstrap system "$(HELPER_JOB)" 2>/dev/null && { echo "The helper is running"; exit 0; }; \
	    sleep 1; \
	done; echo "launchd did not start $(HELPER_JOB)"; exit 1

# Full Disk Access is given to a signature; an ad-hoc one is new every build.
signed:
	@[ "$(CODESIGN_IDENTITY)" != "-" ] || { \
	    echo "The helper needs a certificate to be installed: run make cert, then make install-helper"; exit 1; }

uninstall-helper:
	-@sudo launchctl bootout system/$(HELPER_ID) 2>/dev/null
	sudo rm -f "$(HELPER_JOB)" "$(HELPER_PATH)"
	sudo rm -rf "$(HELPER_DIR)"

# The helper tells Audit which key it trusts when Audit connects, so it is
# started again: Audit then connects anew by itself.
forget-key:
	sudo rm -f "$(HELPER_DIR)/$(HELPER_KEY)"
	-@sudo launchctl kickstart -k system/$(HELPER_ID)

# ── Tests ─────────────────────────────────────────────────────────────────
# None is root, asks for Touch ID or touches the helper that is installed: the
# helper runs on a folder and socket of the test's own, and the windows get a
# stand-in for it (tests/fakes.h).
TEST_ENV = HOME="$(TEST_HOME)" CFFIXED_USER_HOME="$(TEST_HOME)"

UNIT_BINS    = $(patsubst tests/unit/%.m,build/%,$(wildcard tests/unit/*_test.m))
FEATURE_BINS = $(patsubst tests/features/%.m,build/%,$(wildcard tests/features/*_test.m))
UI_CHECK     = build/ui_check
# The helper's parts that a test calls itself.
HELPER_PARTS = build/record_text.o build/watch_list.o
TEST_DEPS    = $(CHECK_H) tests/fakes.h $(APP_OBJS) $(HELPER_PARTS) $(MAKEFILES_USED)

define link_test
	$(CC) $(MFLAGS) $(TEST_FLAGS) $(LDFLAGS) -o $@ $< $(APP_OBJS) $(HELPER_PARTS) $(LDLIBS)
endef

$(UNIT_BINS): build/%: tests/unit/%.m $(TEST_DEPS) | build
	$(link_test)

$(FEATURE_BINS): build/%: tests/features/%.m $(TEST_DEPS) build/audit_helper | build
	$(link_test)

$(UI_CHECK): tests/ui/ui_check.m $(TEST_DEPS) $(ICON) | build
	$(link_test)

test-unit: $(UNIT_BINS)
	$(call run_tests,$(UNIT_BINS))
	@echo "test-unit: ok"

test-features: $(FEATURE_BINS)
	$(call run_tests,$(FEATURE_BINS),$(CURDIR)/build/audit_helper)
	@echo "test-features: ok"

# The windows built in-process, with light and dark snapshots in dev/snapshots.
test-ui: $(UI_CHECK)
	@rm -rf dev/snapshots && mkdir -p dev/snapshots
	$(call run_tests,$(UI_CHECK),$(CURDIR)/dev/snapshots)
	@echo "test-ui: ok"
