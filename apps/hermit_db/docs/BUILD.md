# Building Hermit OS Database Manager

The goals every Hermit OS app has (building, signing, `install`, `clean`,
`test-build`) come from `lib/make/app.mk`, whose first comment lists what an
app's Makefile can set; this app's own Makefile holds the rest.

## Toolchain and dependencies

| What | Version used | How to get it |
|---|---|---|
| clang (Apple) | Xcode command-line tools | `xcode-select --install` |
| SQLite | 3.54 (MacPorts; ≥ 3.27 for `VACUUM INTO`) | `sudo port install sqlite3` |
| pkg-config | MacPorts `pkgconf` | `sudo port install pkgconf` |
| `shared_data` (the shared database module: schema, stamps, location, connections, backups, check) | `lib/shared_data` in this repository | part of the `hermit_os` checkout |
| `shared_ui` (the tool panel, the copy link, the About panel, formatting, the menus, the command table, the Settings window) | `lib/shared_ui` in this repository | part of the `hermit_os` checkout |
| `vault_proof` (one header: what Vault proved about its files) | `lib/vault_proof` in this repository | part of the `hermit_os` checkout |
| MacPorts `glib2`, Python 3.9+, `apps/notes` (the skill's tests only) | see `skill/BUILD.md` | `sudo port install glib2` |

The Makefile finds `pkg-config` on `PATH` or at `/opt/local/bin/pkg-config`
and takes SQLite's flags from it. **MacPorts SQLite on purpose:** Notes,
Tasks and this app open one database file at once (WAL), so they link one
SQLite rather than three versions. No GLib.

Frameworks: Cocoa, ServiceManagement (the login item),
UniformTypeIdentifiers (shared_ui's file picker), CoreFoundation, and, in
libSystem, CommonCrypto for SHA-256 and libproc for the scan of which
processes hold the database open.

**The shared modules.** `lib/make/app.mk` finds them (`SHARED_DATA_DIR`,
`SHARED_UI_DIR`). `shared_db.c` and `shared_lock.c` of shared_data are
compiled into the core with the core's flags; `shared_ui.m`,
`shared_menus.m`, `shared_tool_panel.m`, `shared_commands.m` and
`shared_settings.m` with the app's Objective-C flags (`SHARED_UI` in the
Makefile; the day planner, calendar, hotkey and the rest of shared_ui are not
needed and not built). Change either in lib/ of this repository, for every
app.

## Targets

| Target | Does |
|---|---|
| `make` | builds `hermit_db.app` in this app's folder; incremental, header dependencies via `-MMD -MP`; the icon from `resources/app_icon.png` with the shared `lib/make/app_icon.mk` (`sips` + `iconutil`) |
| `make run` | builds, then runs the daemon in the foreground on `dev/data/shared_data.db` (`HERMIT_SHARED_DB`), log on the terminal |
| `make install` | builds; stops a running installed copy (SIGTERM, an ordinary Quit; SIGKILL after 5 s), copies the bundle to `~/Applications`, reopens it if it was running; then `make -C skill install`, the symlink `~/.claude/skills/hermit_data` |
| `make clean` | removes `build/` and the bundle |
| `make clean-dev` | removes `dev/` (the sandbox and the test data) |
| `make test` | the five release checks below; not a dependency of anything else |
| `make test-build` | a from-scratch build with zero warnings; `plutil -lint`, executable present, `codesign --verify` |
| `make test-unit` | `tests/unit/*_test.c`, linked against the core alone |
| `make test-features` | `tests/features/*_test.c`, the daemon's passes on a scratch database |
| `make test-ui` | `tests/ui/ui_check.m`: the window built in-process, its chrome asserted, light and dark PNG snapshots in `dev/snapshots/` |
| `make test-skill` | `make -C skill test`: the agent skill's Python scripts checked against the shared module and the Notes app's own model code (`skill/BUILD.md`) |

Flags: `-O2 -Wall -Wextra -Werror=unguarded-availability`, compiled for
macOS 14 (`-mmacosx-version-min=14.0`), linked for the build machine's
macOS because MacPorts builds its SQLite for that system (the linker
warns otherwise). `-Wno-unused-parameter` on the Objective-C only (AppKit's
delegate and action signatures). A build has zero warnings; `test-build`
enforces it.

**Code signing.** The first "Apple Development" identity in the keychain,
else ad hoc; `make CODESIGN_IDENTITY="…"` overrides. `build/codesign.id`
records the identity so a change forces a re-sign.

## The names

`src/identity.h` is the one place the app's names are spelled: the
display name, the bundle name (`hermit_db`), the bundle identifier, the
prefixes of the apps' settings, the menu bar's image, the lock file, Vault's
bundle identifier. The Makefile
reads them out of it (`ident`); `resources/Info.plist` holds only what is
constant, the rest is written by `plutil` at bundle time. `VERSION` is
`CFBundleShortVersionString`.

## Tests

Every test runs with `HERMIT_SHARED_DB` set by the Makefile to a file
under `dev/test/<test>/`, and refuses to run otherwise (`tests/check.h`),
so nothing can touch the per-user database. `tests/check.h` is the
harness: `check`, `check_result`, `check_sandbox`, `check_pump` (the main
run loop, which drains the main dispatch queue the passes hand back to).

| Test | Covers |
|---|---|
| `unit/cdb_test` | `src/cdb.[ch]`: creating a database where none is and adopting one that is; the counts; size and SHA-256 of a file (a known digest, an unreadable file); the integrity check on a sound, a foreign and a missing file; the words of every verdict; a backup pass (made, the UTC name, nothing due, retention, a missing file); the policy values and their clamps; the cadence's words; who has the file open (this process, while its connection is); what a crash leaves (log content, a live and an expired backup claim, an unfinished backup folder) and its words; a restore (refused, naming this app, while this process holds the file and changing nothing; made once it does not, the backup's data in place, the pre-restore folder named); path containment; the stamp |
| `unit/vault_file_test` | `src/vault_file.[ch]`: the structure check on KDBX 4 (whole, cut at every length, every header byte changed, bytes after the end), KeePass 1, an unknown version and another file; its backups (named after it, byte for byte, 0600, none while unchanged, none of a damaged file, only its own pruned); a restore (refused while in use, for a damaged backup and at the last moment; made, the replaced file kept); the Vault settings kept over a restore of the shared database; what Vault proved (`lib/vault_proof`): the words for each case, a damaged finding neither copied nor restored, the newest verified backup never pruned, the record bounded; the fixed-name copy (`vault_copy_update`): kept current, set aside when changed elsewhere, never from a damaged file; `src/app_files.[ch]`: the archive, its restore, one that will not unpack; telling what a file is a backup of |
| `unit/app_settings_test` | `src/app_settings.[ch]`, on settings of the sandbox's own name: whose they are, the archive holding them, what is left out, a restore (changed, added and removed ones, the replaced kept), a damaged archive changing nothing, an older archive without any |
| `features/service_test` | `src/service.[ch]`: start (created, the launch check lands on the main thread with the probe's size and digest), the one-copy lock, the first poll's backup, Back Up Now, a check that cannot run reaching the problem hook, the peer scan landing with this process listed, the Vault database (refused, taken on and backed up, damaged, a proof by Vault noticed by itself, remembered over a restart, forgotten), and a stop under a running pass that reports to no one |
| `ui/ui_check` | the window on a scratch database: titled, no header bar, its toolbar, every line present and filled once the check lands, the backup line's folder, warning and cadence, the Connections lines, the commands, Settings writing the policy, a wider window, the switch turning the plate alone, the lantern hiding and showing the window with the app not in front, the Vault side without a file and with the KDBX 3.1 sample from `apps/vault/tests/data`, a file handed over by Vault during a check; no label cut off on either side; light and dark snapshots; the window released on close |

## Layout

```
src/
  identity.h       the names
  look.h           sizes, spacing, timings
  cdb.[ch]         the facts and passes, plain C: open/adopt/create, counts,
                   size, SHA-256, the check, a backup pass, a restore, the
                   policy, who has the file open, what a crash leaves, words
  vault_file.[ch]  the Vault database, a KeePass file, without its password:
                   the structure check, what Vault proved about the contents
                   (lib/vault_proof), its backup series, its restore
  app_files.[ch]   the archive of the apps' files and settings, and its restore
  app_settings.[ch] the settings in macOS's user defaults: exported, put back
  service.[ch]     the daemon: the main connection, the verdict, the passes on
                   workers (libdispatch), the backup poll and the daily check
  db_window.[hm]   the window under the lantern
  settings_window.[hm] Settings: the backups' schedule and folder, the Vault
                   database, starting at login
  app_delegate.[hm] the commands, the menu bar item and its menu, the signals, the lifetime
  main.m
resources/Info.plist
resources/app_icon.png  the artwork, the lantern (the .icns is built from it)
resources/menu_bar_icon.png  the lantern without its glow, 128 px, for the menu bar
tests/             check.h, unit/, features/, ui/
skill/             the hermit_data agent skill: SKILL.md, reference/,
                   scripts/ (Python), its own Makefile, tests and docs
```

## Platform notes

- arm64 and x86_64 macOS 14+; not sandboxed (the database may be
  anywhere local; a lock file in the `run` folder beside it).
- `LSUIElement`: no Dock icon, no menu bar menus. A minimal main menu is
  still built so that ⌘Q, ⌘W and the Edit shortcuts work in the window.
- The login item is `SMAppService.mainAppService` (macOS 13+); the
  registration belongs to the bundle that made it.
