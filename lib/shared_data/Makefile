# shared_data — the shared Notes + Tasks database module (libshared_db.a)
#
#   make          build build/libshared_db.a and the test binary
#   make test     run the tests on staged databases under dev/test/
#   make run      not applicable (a library has nothing to run); says so
#   make install  not applicable (the apps compile src/shared_db.c into
#                 their own core from SHARED_DATA_DIR); says so
#   make clean    remove build/ and dev/test/

CC = clang

# SQLite from MacPorts via pkg-config, which MacPorts installs in
# /opt/local/bin (not on every shell's PATH).
PKGCONF    := $(shell command -v pkg-config 2>/dev/null || echo /opt/local/bin/pkg-config)
PKG_CFLAGS := $(shell $(PKGCONF) --cflags sqlite3)
PKG_LIBS   := $(shell $(PKGCONF) --libs sqlite3)
ifeq ($(PKG_LIBS),)
$(error sqlite3 not found by $(PKGCONF): sudo port install sqlite3 pkgconf; with Homebrew, see the Hermit OS README.md, Prerequisites)
endif

# The code is written for macOS 14, like both apps; the test binary is
# linked for the build machine's macOS because MacPorts builds its SQLite
# for the system it runs on (the linker warns otherwise).
DEPLOY_TARGET = 14.0
LINK_TARGET  := $(shell sw_vers -productVersion | cut -d. -f1).0

# The apps' warning set (-Wall -Wextra), made fatal here: zero warnings.
CFLAGS  = -std=c11 -O2 -Wall -Wextra -Werror -mmacosx-version-min=$(DEPLOY_TARGET) \
          -I src -MMD -MP $(PKG_CFLAGS)
LDLIBS  = -mmacosx-version-min=$(LINK_TARGET) $(PKG_LIBS) -framework CoreFoundation

# Every test database lives here, never anywhere else.  `override`: this
# feeds `rm -rf`, so the command line or environment cannot replace it.
override TEST_DIR = $(CURDIR)/dev/test

LIB       = build/libshared_db.a
LIB_OBJS  = $(patsubst src/%.c,build/%.o,$(wildcard src/*.c))
TEST_BIN  = build/test_shared_db
SMALL_TESTS = build/loop_test build/socket_test build/terms_test

.PHONY: all test run install clean

all: $(LIB) $(TEST_BIN) $(SMALL_TESTS)

$(LIB): $(LIB_OBJS)
	rm -f $@
	ar rcs $@ $^

build/%.o: src/%.c | build
	$(CC) $(CFLAGS) -c -o $@ $<

# The migration test builds its version-100 file from tests/fixtures.
build/test_shared_db.o: tests/test_shared_db.c | build
	$(CC) $(CFLAGS) -DFIXTURE_DIR='"$(CURDIR)/tests/fixtures"' -c -o $@ $<

$(TEST_BIN): build/test_shared_db.o $(LIB)
	$(CC) -o $@ $^ $(LDLIBS)

$(SMALL_TESTS): build/%_test: tests/%_test.c ../test/test_check.h $(LIB) | build
	$(CC) $(CFLAGS) -I ../test -o $@ $< $(LIB) $(LDLIBS)

build:
	mkdir -p build

# HERMIT_SHARED_DB points at the sandbox (docs/PLAN.md hard rule 2); the tests
# also take their directory from SHARED_DB_TEST_DIR and refuse anything
# that is not under dev/test.
test: $(TEST_BIN) $(SMALL_TESTS)
	@for t in $(SMALL_TESTS); do echo "== $$t"; ./$$t || exit 1; done
	rm -rf "$(TEST_DIR)"
	mkdir -p "$(TEST_DIR)"
	HERMIT_SHARED_DB="$(TEST_DIR)/env.db" SHARED_DB_TEST_DIR="$(TEST_DIR)" ./$(TEST_BIN)

run:
	@echo "shared_data is a library: there is nothing to run.  Try 'make test'."

install:
	@echo "shared_data is not installed: Notes and Tasks compile src/shared_db.c"
	@echo "into their own core from SHARED_DATA_DIR (default ../../lib/shared_data, from an app)."

clean:
	rm -rf build "$(TEST_DIR)"

-include build/*.d
