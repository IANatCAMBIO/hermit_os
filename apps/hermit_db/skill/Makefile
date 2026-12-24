# skill/ — the hermit_data agent skill: docs, Python scripts, and their tests
#
#   make          build the two test helpers (the C harness over the Notes
#                 model code, and dbtool over the shared module)
#   make test     run every skill test on staged databases under dev/test/
#   make run      not applicable (the scripts are run by an agent); says so
#   make install  symlink this directory to ~/.claude/skills/hermit_data
#   make clean    remove dev/
#
# The C harness compiles the Notes app's bnbf.c and document.c, extracted
# READ-ONLY with `git show $(NOTES_REF):apps/notes/src/...` from the Hermit
# OS repository into dev/notes_src — not the notes working tree, which
# another work package may be editing.  A stamp file records the ref and the
# commit it named; when either changes (another NOTES_REF, or new commits on
# the branch) the sources are extracted again and the harness rebuilt.  When
# the format and the codec change together, NOTES_WORKTREE=/path/to/notes
# takes the four files from that working tree instead (the stamp then
# records their hash, so an edit there rebuilds the harness too).

CC = clang

PKGCONF    := $(shell command -v pkg-config 2>/dev/null || echo /opt/local/bin/pkg-config)
GLIB_CFLAGS := $(shell $(PKGCONF) --cflags glib-2.0 2>/dev/null)
GLIB_LIBS   := $(shell $(PKGCONF) --libs glib-2.0 2>/dev/null)
SQL_CFLAGS  := $(shell $(PKGCONF) --cflags sqlite3 2>/dev/null)
SQL_LIBS    := $(shell $(PKGCONF) --libs sqlite3 2>/dev/null)
# Only the build needs GLib: `make clean`, `make run` and `make install`
# work without it.
ifneq ($(filter-out clean run install,$(or $(MAKECMDGOALS),all)),)
ifeq ($(GLIB_LIBS),)
$(error glib-2.0 not found by $(PKGCONF): sudo port install glib2 pkgconf; with Homebrew, see the Hermit OS README.md, Prerequisites)
endif
endif

PYTHON ?= python3

# The Hermit OS repository root (this skill is apps/hermit_db/skill/).
HERMIT_ROOT ?= $(abspath $(CURDIR)/../../..)

# The shared module the scripts are checked against: its header (the
# default note title, the constants test_constants.py mirrors) and its
# library (dbtool).
SHARED_DATA_DIR ?= $(HERMIT_ROOT)/lib/shared_data
ifeq ($(wildcard $(SHARED_DATA_DIR)/src/shared_db.h),)
$(error $(SHARED_DATA_DIR) not found; set SHARED_DATA_DIR=/path/to/shared_data)
endif

# Where Claude Code looks for skills, and this skill's name there.
SKILL_LINK = $(HOME)/.claude/skills/hermit_data

# The ref of the Hermit OS repository the Notes model code is taken from.
NOTES_REF  ?= main
NOTES_WORKTREE ?=

LINK_TARGET := $(shell sw_vers -productVersion | cut -d. -f1).0
CFLAGS = -std=c11 -O1 -g -Wall -Wextra -Werror -mmacosx-version-min=$(LINK_TARGET)

# Everything generated lives under dev/ (`override`: it feeds rm -rf).
override DEV      = $(CURDIR)/dev
override TEST_DIR = $(DEV)/test
NOTES_SRC = $(DEV)/notes_src
NOTES_STAMP = $(NOTES_SRC)/.notes_ref
HARNESS   = $(DEV)/bin/bnbf_harness
DBTOOL    = $(DEV)/bin/dbtool
SHARED_LIB = $(SHARED_DATA_DIR)/build/libshared_db.a

NOTES_FILES = bnbf.h bnbf.c document.h document.c

.PHONY: all test run install clean FORCE

all: $(HARNESS) $(DBTOOL)

# Rewritten only when "REF COMMIT" (or "worktree HASH") differs from what
# it holds, so the extracted sources (which depend on it) are refreshed
# exactly then.
$(NOTES_STAMP): FORCE
	@mkdir -p $(NOTES_SRC)
	@if [ -n "$(NOTES_WORKTREE)" ]; then \
	    want="worktree $$(cat $(addprefix $(NOTES_WORKTREE)/src/,$(NOTES_FILES)) | shasum | cut -c1-40)"; \
	else \
	    want="$(NOTES_REF) $$(git -C "$(HERMIT_ROOT)" rev-parse --verify --quiet '$(NOTES_REF)^{commit}')" \
	        && [ "$${want#* }" != "" ] || { echo "ref $(NOTES_REF) not found in $(HERMIT_ROOT)"; exit 1; }; \
	fi; \
	if [ "$$(cat $@ 2>/dev/null)" != "$$want" ]; then \
	    echo "notes sources: $$want"; echo "$$want" > $@; fi

$(NOTES_SRC)/%: $(NOTES_STAMP)
	@if [ -n "$(NOTES_WORKTREE)" ]; then cp "$(NOTES_WORKTREE)/src/$*" $@.tmp; \
	else git -C "$(HERMIT_ROOT)" show '$(NOTES_REF):apps/notes/src/$*' > $@.tmp; fi && mv $@.tmp $@

$(HARNESS): tests/bnbf_harness.c $(SHARED_DATA_DIR)/src/shared_db.h \
            $(addprefix $(NOTES_SRC)/,$(NOTES_FILES))
	mkdir -p $(DEV)/bin
	$(CC) $(CFLAGS) $(GLIB_CFLAGS) $(SQL_CFLAGS) -I$(NOTES_SRC) -I$(SHARED_DATA_DIR)/src -o $@ \
	    tests/bnbf_harness.c $(NOTES_SRC)/bnbf.c $(NOTES_SRC)/document.c $(GLIB_LIBS)

$(SHARED_LIB): $(SHARED_DATA_DIR)/src/shared_db.c $(SHARED_DATA_DIR)/src/shared_db.h
	$(MAKE) -C $(SHARED_DATA_DIR) build/libshared_db.a

$(DBTOOL): tests/dbtool.c $(SHARED_LIB)
	mkdir -p $(DEV)/bin
	$(CC) $(CFLAGS) $(SQL_CFLAGS) -I$(SHARED_DATA_DIR)/src -o $@ tests/dbtool.c $(SHARED_LIB) $(SQL_LIBS) \
	    -framework CoreFoundation

# HERMIT_SHARED_DB points into the sandbox (lib/shared_data/docs/PLAN.md hard rule 2) so a
# script that resolves the default path can only ever find a test file;
# HOME is NOT relied on (the scripts take the home directory from pwd).
test: all
	rm -rf "$(TEST_DIR)"
	mkdir -p "$(TEST_DIR)"
	HERMIT_SHARED_DB="$(TEST_DIR)/env.db" SKILL_TEST_DIR="$(TEST_DIR)" \
	SKILL_HARNESS="$(HARNESS)" SKILL_DBTOOL="$(DBTOOL)" \
	SKILL_SHARED_SRC="$(SHARED_DATA_DIR)/src" \
	    $(PYTHON) -B tests/run_tests.py

run:
	@echo "The skill has nothing to run: an agent runs scripts/*.py.  Try 'make test'."

# install: the symlink Claude Code finds the skill through.  An existing
# link is replaced; anything else at that path is left alone and reported.
install:
	@mkdir -p "$(dir $(SKILL_LINK))"
	@if [ -e "$(SKILL_LINK)" ] && [ ! -L "$(SKILL_LINK)" ]; then \
	    echo "$(SKILL_LINK) exists and is not a symlink; not replaced"; exit 1; fi
	@ln -sfn "$(CURDIR)" "$(SKILL_LINK)" && echo "Installed the skill: $(SKILL_LINK) -> $(CURDIR)"

clean:
	rm -rf "$(DEV)"
