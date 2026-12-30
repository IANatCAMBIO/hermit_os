# Building Hermit OS

Every component is plain C or Objective-C built by a plain Makefile with
`clang`: no Xcode project, no SwiftUI, no package manager beyond MacPorts
(or Homebrew).
The top-level `Makefile` runs the components' own Makefiles in order; each
component's `docs/BUILD.md` has its details (every
target, test layout, platform notes).

## Toolchain and dependencies

| Need | Version | Used by | How to get it |
|---|---|---|---|
| macOS | 14 (Sonoma) or later | everything | — |
| Xcode Command Line Tools | `clang`, the macOS SDK, `sips`, `iconutil`, `plutil` | everything | `xcode-select --install` |
| MacPorts `sqlite3` | 3.54 (≥ 3.35 for `RETURNING`) | lib/shared_data, and every app that compiles it in (Notes, Tasks, Browser, Files, Vault, Audit, Database Manager) | `sudo port install sqlite3` |
| MacPorts `pkgconf` | — | finding sqlite3 and glib2 | `sudo port install pkgconf` |
| MacPorts `glib2` | 2.88 | Notes and Tasks (their cores), the Database Manager's skill tests | `sudo port install glib2` |
| CMake | 3.15 or later | `mods/ammonia`, which `make` leaves out | `sudo port install cmake` |
| Python | 3.9 or later | the Database Manager's agent skill and its tests | MacPorts or the system's |

Put MacPorts first on the path so its `pkg-config` is found:
`export PATH=/opt/local/bin:$PATH`.

### Homebrew instead of MacPorts

MacPorts is what the suite is developed and tested with. The Makefiles take
every library from `pkg-config`, so Homebrew's can be used in its place:

```sh
brew install sqlite glib pkgconf
export PATH="$(brew --prefix)/bin:$PATH"
export PKG_CONFIG_PATH="$(brew --prefix sqlite)/lib/pkgconfig"
```

`PKG_CONFIG_PATH` is required. Homebrew's `sqlite` is keg-only (not linked
into Homebrew's `lib`), and its `pkg-config` also knows macOS's own SQLite,
so without the variable most apps build against the wrong library (Files,
Vault and Audit, which link `libsqlite3.a`, stop with an error).
`pkg-config --libs sqlite3` shows which one is found.

### One SQLite

Every process that opens the shared database must link the **same**
SQLite, never the system's: the apps and the Database Manager share one
file in WAL mode. Build every app with the same package manager; to change
over, run `make clean` and then `make install` for the whole suite.

## Layout

```
lib/shared_data/   the shared SQLite database module (schema, location, backups, checks)
lib/shared_ui/     the shared AppKit interface pieces (tool panel, tables, About panel, ...)
lib/vault_fill/    what Browser and Vault say when Browser fills from Vault (one header)
lib/vault_proof/   what Vault proved about its database, for the Database Manager (one header)
lib/icon_draw/     draws an app's icon from a description of its shape
lib/make/          Makefile fragments: app.mk (building, signing, installing and checking an app),
                   tweak.mk (the same for a mod), app_icon.mk (the icon),
                   draw_icon.mk (an icon drawn by a program), cert.mk (a signing certificate
                   of an app's own)
lib/test/          test_check.h, the harness every test program uses; test_ui.h, for the interface tests
apps/<app>/        one app each, every one laid out the same way (below)
mods/<mod>/        one optional change to macOS each, laid out as the apps are; ammonia/ is the
                   loader the tweaks among them need
icons/             the masters of every app's icon, kept for reuse
docs/              PORTING.md: what moving the suite to another toolkit would take;
                   DISABLING_SIP.md: turning System Integrity Protection off for the tweaks, and on again
tools/migrate/     the one-time camb.io → Hermit OS migration (make migrate), and the move of
                   Notes' and Tasks' files into the Hermit OS folder (their make install)
tools/git-hooks/   the pre-push hook (make hooks)
```

Every app folder has the same layout; a folder that is not listed is not
there, and an app leaves out the ones it has no use for:

```
Makefile VERSION README.md   (LICENSE.<project> only for inherited code
                              under another licence)
src/          the app's own code, flat; identity.h holds its names (bundle id, data
              folder), which the Makefile reads too
resources/    exactly what the bundle ships: Info.plist, app_icon.png (1024 px), ...
tests/        check.h, unit/, features/, ui/, data/ (fixtures)
tools/        developer programs and scripts, never shipped
docs/         USER_GUIDE.md, BUILD.md, developer documents and the README's
              images (docs/images/)
vendor/       third-party code as published, with vendor/README.md
skill/        the app's Claude Code skill, if it has one
plugins/      plugins the app loads, if any
build/ dev/   generated, gitignored
```

Every icon is `resources/app_icon.png`, built into `build/app_icon.icns`
by `lib/make/app_icon.mk`.

The apps compile the libraries in from source. Each app's Makefile sets
`HERMIT_ROOT ?= $(abspath $(CURDIR)/../..)`, and from it
`SHARED_DATA_DIR ?= $(HERMIT_ROOT)/lib/shared_data` and
`SHARED_UI_DIR ?= $(HERMIT_ROOT)/lib/shared_ui`; Browser and Vault also
set `VAULT_FILL_DIR ?= $(HERMIT_ROOT)/lib/vault_fill`, Vault and the
Database Manager `VAULT_PROOF_DIR ?= $(HERMIT_ROOT)/lib/vault_proof`. Override any of them
on the `make` command line to build against another copy.

## Targets

Run from the repository root:

| Target | What it does |
|---|---|
| `make` | build the libraries, every app and the mods, stopping at the first failure |
| `make run APP=<app>` | build and run one app (`APP` is a folder under `apps/`); Notes, Tasks, Browser and the Database Manager run against sandbox data under their own `dev/`, never your real data; the others, Files, Vault and Audit among them, open as the installed app does, on your real data and settings |
| `make install` | install every app in `~/Applications`, and Sparrow, last, in `/Applications` (no `sudo`) |
| `make install-mods` | install the mods (the tweaks ask for `sudo` and need Ammonia; `classic_cursor` and the window-corner settings do not) |
| `make test` | run every component's release checks; all run, and the failures are listed at the end |
| `make clean` | remove every component's build products |
| `make migrate` | build `tools/migrate/build/hermit_migrate`, then move this Mac from the camb.io apps to Hermit OS (README.md, "Migrating from camb.io") |
| `make hooks` | point git at `tools/git-hooks` (the IANatCAMBIO-only pre-push hook) |

Each component's own Makefile has `make`, `make run`, `make install`,
`make test` (where it has tests) and `make clean`, and usually narrower
test targets (`test-unit`, `test-features`, `test-ui`).

## Platform notes

- **macOS 26.** Every app sets `UIDesignRequiresCompatibility` in its
  `Info.plist`, so it keeps the pre-26 appearance without a tweak.
- **The package manager's libraries and the deployment target.** Every app is
  compiled for macOS 14. The package manager's SQLite and GLib are built for
  the macOS they were installed on, so the apps that link them (Notes, Tasks,
  Browser, Files, Vault, Audit and the Database Manager) run on the macOS they
  were built on or later.
- **Interface tests** (`test-ui`) open real windows; run them in a logged-in
  session, not over SSH.
- **The tweaks** in `mods/` (all but `classic_cursor`) are injected into
  other processes by Ammonia, which needs System Integrity Protection off and
  the arm64e ABI enabled; see `docs/DISABLING_SIP.md` and
  `mods/ammonia/README.md`.
