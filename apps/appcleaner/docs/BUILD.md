# Building appcleaner

The goals every Hermit OS app has (building, signing, `install`, `clean`,
`test-build`) come from `lib/make/app.mk`, whose first comment lists what an
app's Makefile can set; this app's own Makefile holds the rest.

## Toolchain

- **Compiler**: clang (ships with Xcode Command Line Tools)
- **Standard**: C11
- **Platform**: macOS 14+

## Dependencies

No external libraries. All runtime dependencies are macOS built-ins:

| Tool | Used for |
|------|----------|
| `mdfind` | Spotlight query to enumerate installed `.app` bundles |
| `mdls` | Read per-app Spotlight metadata (bundle ID, name, version, size) |
| `codesign` | Read team identifier (sensitivity=3 only); sign `AppCleaner.app` (Apple Development identity if present, else ad hoc) |
| `sips`, `iconutil` | Build `build/app_icon.icns` from `resources/app_icon.png` (`make`); turn `resources/stub_icon.png` into a stub's icon (CLI) |
| `plutil` | Stamp the version and build date into `Info.plist`; lint it in `make test-build` |
| `claude` | Claude Code, run with `-p` to review every orphan scan before its results are shown, and `auth status` to tell a missing sign-in from a refused one when that fails. Optional: without it a scan still completes, unfiltered and without notes, and says why |

The GUI additionally links the Cocoa framework (macOS 14+, Xcode Command Line
Tools provide the SDK) and is compiled as Objective-C with ARC.

## Build

```sh
make          # builds build/appcleaner and AppCleaner.app
make run      # builds and opens AppCleaner.app
make install  # AppCleaner.app to $(INSTALL_DIR) (default ~/Applications); restarts a running copy
sudo make install-cli  # the CLI to /usr/local/bin (root-owned); its stubs take their icon from the installed app
make clean    # removes AppCleaner.app and build/
```

## Tests

None of the test targets is a dependency of `all`, `run` or `install`: run
`make test` when cutting a release, not on every build.

```sh
make test        # test-build, then test-unit
make test-build  # clean rebuild with no warnings, plutil -lint, codesign --verify
make test-unit   # the orphan scanner and its string helpers; the stub placeholder
```

`test-unit` builds `tests/unit/orphan_test.c` against the engine objects and runs
it. It points `HOME` at a scratch directory it creates under `/tmp`, seeds it
with the cases it wants to check (a departed app's files, an installed app's
files, a UUID directory, `.ssh`, an application bundle) and asserts only about
paths inside that tree, so it never touches real data and never deletes
anything — the scanner only reports. The scratch tree is removed at the end.
It then builds and runs `tests/unit/stub_test.c`, which makes stubs in a
scratch directory of its own (one with the shipped `resources/stub_icon.png`,
so it runs sips and iconutil) and removes it afterwards.

There are no `test-features` or `test-ui` targets yet: the interface is still
driven by hand.

## Source layout

```
src/
  main.c    command dispatch and option parsing
  apps.c/h  app discovery (Spotlight) and lookup
  scan.c/h  leftover file scanning, name tokens and fingerprint matching
  orphan.c/h  the reverse scan: files no installed app owns, grouped by app
              (linked into AppCleaner.app and the tests, not into the CLI)
  clean.c/h recursive deletion with dry-run support
  gui.m     AppCleaner.app: dropzone / list window, review panel, leftover
            scan, delete
  disk.c/h  disk usage analysis (du, caches, logs)
  util.c/h  string helpers, path expansion, size formatting
resources/
  Info.plist    bundle metadata copied into AppCleaner.app (version and build date stamped by make)
  app_icon.png  the app icon, 1024 px; packed into build/app_icon.icns by
                lib/make/app_icon.mk (sips and iconutil)
  stub_icon.png the stubs' icon, shipped in AppCleaner.app; the CLI reads it
                from the app installed in INSTALL_DIR
tests/
  check.h       the assertion harness the unit tests share
  unit/orphan_test.c  checks for orphan.c and the helpers it uses
  unit/stub_test.c    checks for stub.c: identity, the bundle, the stub marker
VERSION         the bundle version; edit it to change it
build/          objects, the appcleaner tool, the icon and test binaries (generated)
```
