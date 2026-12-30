# Building shared_data

## Toolchain and dependencies

| What | Version used | How to get it |
|---|---|---|
| clang (Apple) | Xcode command-line tools | `xcode-select --install` |
| SQLite | 3.54 (MacPorts; needs ≥ 3.27 for `VACUUM INTO`) | `sudo port install sqlite3` |
| pkg-config | MacPorts `pkgconf` | `sudo port install pkgconf` |

The Makefile finds `pkg-config` on `PATH` or at `/opt/local/bin/pkg-config`
and takes SQLite's flags from it.  The module is plain C11 plus SQLite: no
GLib, no AppKit.  It uses only POSIX / Darwin system calls besides
(`statfs`, `realpath`, `getpwuid`, `fork` in the tests).

## Targets

| Target | Does |
|---|---|
| `make` | builds `build/libshared_db.a`, `build/test_shared_db` and the three small tests (`build/loop_test`, `socket_test`, `terms_test`) |
| `make test` | wipes and recreates `dev/test/`, then runs the tests with `HERMIT_SHARED_DB` and `SHARED_DB_TEST_DIR` pointing into it |
| `make clean` | removes `build/` and `dev/test/` |
| `make run` | not applicable (a library); prints a note |
| `make install` | not applicable (the apps compile the source in); prints a note |

Flags: `-std=c11 -O2 -Wall -Wextra -Werror`, compiled for macOS 14
(`-mmacosx-version-min=14.0`, as both apps), the test binary linked for the
build machine's macOS because MacPorts builds its SQLite for that system.
Zero warnings is enforced by `-Werror`.

## How the apps build it

`lib/make/app.mk`, which every app's Makefile includes, finds the library
(`SHARED_DATA_DIR`), adds its `src` to the include path and compiles its
files with the app's own flags.  Notes, Tasks, Audit and Pomodoro link all of them
(`$(SHARED_DATA_OBJS)`); the others link `build/shared_db.o` with what else
they need: Browser and Vault `shared_socket.o`, the Database Manager
`shared_lock.o`, Files `shared_query.o` and `shared_attachments.o`.  The apps
include the headers of the files they link; `shared_db_internal.h` is for
this module's tests.

The module uses CoreFoundation (`CFStringFold`, for the migration's
Unicode case-insensitive title check, which SQLite cannot do): a program
linking it adds `-framework CoreFoundation` (the apps link AppKit, which
brings it).

## Tests

`tests/loop_test.c`, `tests/socket_test.c` and `tests/terms_test.c` cover
the timers, the sockets and the search terms; everything else is in `tests/test_shared_db.c`.  Every file it creates is under
`dev/test/` (gitignored); it refuses to run unless `SHARED_DB_TEST_DIR`
and `HERMIT_SHARED_DB` point into a `dev/test` directory, and it never
touches the real `~/Library` (path resolution and the location check are
tested through `shared_db_internal.h` on staged directories).

The stress test forks `STRESS_PROCS` (4) writers × `STRESS_TXNS` (400)
transactions that also CREATE the file concurrently (atomic creation: one
wins the `link()`, the rest open its file); for a longer soak compile it
with e.g. `-DSTRESS_PROCS=8 -DSTRESS_TXNS=2000`.  The backup crash test
forks a child that kills itself with SIGKILL from an SQLite progress
handler once VACUUM INTO has opened its copy, then checks that only the
temporary directory is left and that a later run removes it once stale
(it back-dates the leftover with `touch -t`, so it does not wait an hour).
The whole suite takes well under a second and writes a few MB.

## The agent skill's tests

The `hermit_data` skill (`../../apps/hermit_db/skill`) checks its Python scripts
against this module: `make -C ../../apps/hermit_db/skill test` builds
`build/libshared_db.a` here and runs `dbtool` over it.  Its own BUILD.md
has the details.

## Platform notes

macOS only (`statfs` `MNT_LOCAL`, the `~/Library` layout).  A network
volume is refused because SQLite's WAL shared memory does not work there.
Creating the database and publishing a backup use `link()` so that an
existing file is never replaced; on a volume without hard links
(FAT/exFAT: `link()` fails with ENOTSUP / EOPNOTSUPP / EPERM / EXDEV) both
fall back, through one helper, to `renamex_np(RENAME_EXCL)`, which has the
same no-overwrite guarantee where the volume supports it (untested here:
the build machine has no such volume).
