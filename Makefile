# =============================================================================
# Hermit OS — top-level Makefile
#
#   make                build the shared libraries, every app and the mods
#   make run APP=notes  build and run one app (any folder under apps/)
#   make install        install every app but Sparrow in ~/Applications (no sudo)
#   make install-mods   install the mods (needs sudo and Ammonia; see mods/README.md)
#   make test           run every release check that has one
#   make clean          remove every build product
#   make migrate        move this Mac from the camb.io apps to Hermit OS
#                       (once; quit the apps first; see README.md)
#   make hooks          use tools/git-hooks (the IANatCAMBIO-only pre-push)
#
# Each component is a plain Makefile project of its own and can be built
# from its folder; this file only runs them in order.  Libraries first:
# the apps compile lib/shared_data and lib/shared_ui in from source.
# =============================================================================

LIBS = lib/shared_data lib/shared_ui
APPS = apps/hermit_db apps/notes apps/tasks apps/browser apps/files apps/vault \
       apps/markdown_preview apps/appcleaner apps/solitaire apps/go_fish \
       apps/santa_cam apps/shepherd apps/pomodoro apps/drives apps/sparrow
# Sparrow needs System Integrity Protection off, a certificate of its own and
# a place in /Applications, so `make install` leaves it out: its README says how.
OPTIONAL = apps/sparrow
MODS = mods

TESTED = $(LIBS) $(APPS) $(MODS)

MIGRATE_DIR    = tools/migrate
MIGRATE_HELPER = $(MIGRATE_DIR)/build/hermit_migrate

.PHONY: all run install install-mods test clean migrate hooks

all:
	@for d in $(LIBS) $(APPS) $(MODS); do \
	    echo "==> $$d"; $(MAKE) -C $$d || exit 1; done

run:
	@test -n "$(APP)" || { echo "usage: make run APP=<one of: $(notdir $(APPS))>"; exit 1; }
	@test -d apps/$(APP) || { echo "no app apps/$(APP)"; exit 1; }
	$(MAKE) -C apps/$(APP) run

install:
	@for d in $(filter-out $(OPTIONAL),$(APPS)); do \
	    echo "==> $$d"; $(MAKE) -C $$d install || exit 1; done

install-mods:
	@for d in $(MODS); do \
	    echo "==> $$d"; $(MAKE) -C $$d install || exit 1; done

# Every suite runs even after one fails; the summary lists the failures.
test:
	@failed=""; for d in $(TESTED); do \
	    echo "==> $$d"; $(MAKE) -C $$d test || failed="$$failed $$d"; done; \
	if [ -n "$$failed" ]; then echo "failed:$$failed"; exit 1; fi; \
	echo "all release checks passed"

clean:
	@for d in $(LIBS) $(APPS) $(MODS); do $(MAKE) -C $$d clean || exit 1; done
	rm -rf $(MIGRATE_DIR)/build

$(MIGRATE_HELPER): $(MIGRATE_DIR)/hermit_migrate.c
	mkdir -p $(dir $@)
	clang -std=c11 -O2 -Wall -Wextra -Werror -o $@ $< \
	    -framework CoreFoundation -framework CoreServices -framework Security

migrate: $(MIGRATE_HELPER)
	sh $(MIGRATE_DIR)/migrate_from_cambio.sh "$(CURDIR)/$(MIGRATE_HELPER)"

hooks:
	git config core.hooksPath tools/git-hooks
	@echo "pre-push hook active: pushes only as IANatCAMBIO, only to git@cambio.github.com:IANatCAMBIO/..."
