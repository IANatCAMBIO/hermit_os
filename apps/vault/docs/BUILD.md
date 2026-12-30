# Build

The goals every Hermit OS app has (building, signing, `install`, `clean`,
`test-build`) come from `lib/make/app.mk`, whose first comment lists what an
app's Makefile can set; this app's own Makefile holds the rest.

How to build and test Vault. See [README.md](../README.md) to install it and
[USER_GUIDE.md](USER_GUIDE.md) to use it.

## Toolchain

- **Compiler**: `clang` (Apple LLVM, from the Xcode Command Line Tools).
  Xcode itself is not needed and not used: there is no Xcode project, no
  nib, no storyboard, and no XCTest.
- **SDK**: the macOS SDK the Command Line Tools install (tested with 26.5).
- **Minimum macOS**: 14.0 (Sonoma), set with `-mmacosx-version-min=14.0`.
  `-Werror=unguarded-availability` makes a newer API without an
  `@available` check a build error.
- **Language**: Objective-C with ARC (`-fobjc-arc`), and C for argon2.

```sh
xcode-select --install
```

## Dependencies

Only SQLite has to be installed (below). Everything else Vault links is
either part of macOS or compiled from source in this repository.

**Vendored libraries** (`vendor/`), kept as plain files in their upstream
layout; where each came from, at which commit, and the few patches Vault
carries are listed in [vendor/README.md](../vendor/README.md):

| Library | What Vault uses it for |
|---|---|
| KeePassKit | reading and writing KeePass databases, ciphers, key derivation, OTP, Auto-Type sequences |
| argon2 | the Argon2 key derivation KeePassKit calls (C) |
| KissXML | the XML inside a KDBX file, and XML import and export |
| TransformerKit | value transformers used by the interface |
| HNHUi | MacPass's own controls (token fields, sheets, the password field) |
| DDHotKey | the global Auto-Type shortcut |

KeePassKit is GPL 3, like the MacPass code; the others are MIT, CC0/Apache 2.0 or
similarly permissive. Each library's licence stays in its folder.

**Hermit OS shared interface:** `lib/shared_ui` in this repository (the
table that selects on mouse-down, the About panel, layout helpers, the
menus, the tool panel and the Settings window),
compiled in from source. It is found at `../../lib/shared_ui`, or set
`SHARED_UI_DIR`. The day planner, calendar and Quick Task hotkey modules
are left out, along with the frameworks they would pull in.

**Filling Browser:** `lib/vault_fill` in this repository holds
`vault_protocol.h`, what Vault and Browser say when Browser fills a
sign-in (`src/browser_fill.m` is Vault's end). It is header only and
includes `lib/shared_data/src/shared_db.h` for the Hermit OS data
folder; the socket is `lib/shared_data/src/shared_socket.c`, compiled in.
Set `VAULT_FILL_DIR` or
`SHARED_DATA_DIR` to find them elsewhere. Vault answers only Browser,
whose bundle identifier the Makefile reads from
`apps/browser/src/identity.h` (`BROWSER_IDENTITY`) and checks against
Vault's own signing certificate: build and install both apps with the
same `CODESIGN_IDENTITY`.

**Proving the database:** `lib/vault_proof` holds `vault_proof.h`, the
record of which files Vault found sound (`src/contents_proof.m` writes it)
and Hermit OS Database Manager reads. The record is in the shared database,
so `lib/shared_data/src/shared_db.c` is compiled in; it is all Vault does
with that database, and Vault never creates it. Set `VAULT_PROOF_DIR` to
find the header elsewhere.

**Hermit OS Database Manager:** `src/manager_offer.m` hands it a new
database to look after. Its bundle identifier is read from
`apps/hermit_db/src/identity.h` (`MANAGER_IDENTITY`).

**SQLite:** MacPorts' (`sudo port install sqlite3 pkgconf`), the build every
Hermit OS app uses on that file. Its static library is linked in, so Vault
runs without MacPorts. MacPorts builds it for the macOS it runs on, so that
is also the oldest macOS the built app runs on.

**Apple frameworks**:

| Framework | Purpose |
|---|---|
| Cocoa | AppKit and Foundation |
| Carbon | the global Auto-Type hotkey (DDHotKey) and keyboard layouts for typing |
| Quartz | Quick Look of attachments |
| Security | secure random numbers (keys, salts, generated passwords) |
| CoreImage | reading and drawing QR codes for one-time codes |
| UniformTypeIdentifiers | database types for the open panel |
| UserNotifications | Auto-Type and merge notifications |
| ScreenCaptureKit | reading other apps' window titles for Auto-Type |
| libxml2 | KissXML's parser (from the SDK) |

At build time the Makefile also runs `sips`, `iconutil`, `plutil` and
`codesign`, all in `/usr/bin`.

## Build targets

| Command | What it does |
|---|---|
| `make` | build `Vault.app` in this folder (incremental) |
| `make run` | build, then open it |
| `make install` | build; quit an installed Vault that is running, copy to `~/Applications/Vault.app`, register it with Launch Services and unregister the bundles in the build tree (so file types and their icons come from the installed copy), reopen it |
| `make clean` | remove `build/` and `Vault.app` |
| `make test` | all four release checks below |
| `make test-build` | from-scratch build of a copy of the sources, zero warnings, `plutil -lint`, executable present, `codesign --verify --strict` |
| `make test-unit` | models and helpers, MacPass's own test suite among them |
| `make test-features` | each user-visible feature driven through Vault's code on scratch databases |
| `make test-ui` | the real windows built in-process: chrome, layout, release, snapshots |

`make -j$(sysctl -n hw.ncpu)` builds in parallel; a clean build compiles
about 280 files.

The test targets are never part of `make`, `run` or `install`; run them
before a release.

## Tests

Each test is a plain program with a `main()`, sharing the small harness
in `tests/check.h` (one `ok` or `FAIL` line per check; non-zero exit on any
failure). They link against every Vault object except `main.o`.

Each program runs from a bundle of its own under `build/tests`, whose
Info.plist is Vault's with its own identifier and no document types, and
whose Resources link to `Vault.app`'s, so strings and icons
load as they do in Vault. Each runs with `HOME` set to a fresh
scratch folder, so tests never see your databases.
Settings are kept apart differently, since the preferences daemon
ignores `HOME`: each test has its own identifier
(`io.camb.hermit.vault.test.<name>`), `tests/check.h` refuses to run under
any other, and the domain is emptied before and after the run, so
Vault's own preferences (`io.camb.hermit.vault`) are never read or
written. A test that hangs is
killed after 120 seconds and fails.

The sample databases are `tests/data/test_password_1234.kdb` and
`.kdbx` (password `1234`); tests open scratch copies, never the originals.

| Program | What it checks |
|---|---|
| `tests/unit/autotype_test.m` | Auto-Type sequences become the right key presses: special keys in any case, modifiers, F1–F19, placeholders typed character by character, repetition, custom fields by key (MacPass's MPTestAutotype) |
| `tests/unit/autotype_delay_test.m` | `{DELAY 200}` and `{DELAY=200}` parse to local and global delays; a delay waits as long as it says |
| `tests/unit/custom_attribute_getter_test.m` | the dynamic getter for a custom field returns its value, nil for an unknown key |
| `tests/unit/database_loading_test.m` | both samples load and unlock; a wrong password is refused with an error; the `.kdbx` tree is KDBX |
| `tests/unit/document_test.m` | a new empty and a new untitled document (Argon2id, so KDBX 4) |
| `tests/unit/keepass_file_types_test.m` | the KeePass file types hold Vault's kdbx and kdb types and the type a .kdbx file actually gets, only types for those extensions, none twice; the types Vault is made the default for add .keyx; the apps opening them never include the program itself. Making Vault the default is not run: it would change the machine's real default apps |
| `tests/unit/kdbx_format_test.m` | a new database is written as KDBX 4.0 with Argon2id at 64 MiB, 30 passes, 4 lanes; a file is never written in an older KDBX version than it was read at, and a copy keeps that; a moved entry or group makes the file KDBX 4.1 and its previous group is saved and read back; which databases are offered an upgrade (KeePass 1, KDBX 3.1, KDBX 4 on AES-KDF, weak Argon2), how they are described, and that an upgrade keeps Argon2d; Argon2's benchmark finds iterations for a delay at the key derivation's memory and threads, a derivation with them takes about that long, and invalid parameters give 0 |
| `tests/unit/index_path_test.m` | `-[NSIndexPath containsIndexPath:]` |
| `tests/unit/key_mapper_test.m` | characters map to keys and back on the current keyboard layout |
| `tests/unit/pickchars_parser_test.m` | `{PICKCHARS}` options, valid and invalid, and down-arrow conversion |
| `tests/unit/search_context_test.m` | which fields are searched is remembered; the text searched for is not stored |
| `tests/features/database_upgrade_test.m` | unlocking the KDBX 3.1 sample offers the upgrade (its window is ordered in, fully transparent, as AppKit attaches sheets only to windows on screen); Upgrade and Save writes KDBX 4.0 with Argon2id and the entry intact; Not Now with Don't ask again leaves the file alone and stops the offer; a `.kdb` database saved as a new `.kdbx` file is KDBX 4 and the `.kdb` file is unchanged |
| `tests/features/database_settings_test.m` | Database Settings ▸ Security: choosing Argon2id shows its defaults; Generate Parameters is disabled while it measures and fills in the iterations; OK puts them on the database, and unlocking with them takes about a second |
| `tests/features/menu_bar_test.m` | with Keep Vault in the menu bar on (the default) the chest is in the menu bar at 20 points; Vault leaves the Dock with no window open; ⌘M and a window's Minimize button go to the menu bar object; Minimize hides the window and Vault leaves the Dock, Show Vault brings it back; clicking the chest hides the window, even with Vault not in front, and shows it again; closing the last window never quits; closing a window closes its database, but with Keep databases unlocked in the menu bar when their window is closed on, an unlocked one is hidden still unlocked and the chest brings it back, while a locked one closes; turning the setting off takes the chest away, brings hidden windows back and gives Minimize back to the window. Vault's Dock icon comes and goes while it runs |
| `tests/features/database_test.m` | open and unlock both formats, wrong password, toolbar search, add an entry and a group, edit and undo, Save As and reopen, lock and unlock |
| `tests/features/contents_proof_test.m` | a save as KDBX 4 is read back and recorded as sound, as is an unlock; nothing for KDBX 3.1, a copy saved elsewhere or a wrong password; a changed byte in the encrypted data is recorded as damage; a save damaged, cut short or missing on disk is reported, a file another program saved with another key is not |
| `tests/features/key_file_test.m` | a .keyx file opened from Finder is chosen on a locked database's unlock screen, which stays locked; with none open it opens no document |
| `tests/features/master_key_test.m` | the unlock form and Change Password with a password only, a key file only and both: each saved database opens with its new key and not with the old one; a key file that cannot be read is refused and leaves the old key in use |
| `tests/features/import_merge_test.m` | importing XML opens a new, unsaved database and leaves the open one alone; merging a file that has been given a new password keeps that password, unless it was changed here since |
| `tests/features/data_loss_test.m` | a file that cannot be read neither replaces the open database nor becomes an empty attachment; an edit made while a save runs is saved before the database locks |
| `tests/features/file_change_lock_test.m` | the database locks while the question about a changed file is open, and neither the file's changes nor unsaved ones are lost |
| `tests/features/autotype_test.m` | an entry's default sequence becomes keystrokes; global Auto-Type picks entries by window title and by window association; the Auto-Type builder's Set Autotype Sequence writes to the entry |
| `tests/features/password_generator_test.m` | the generator honours length, character classes, "ensure occurrence" and custom characters; entropy grows with length |
| `tests/features/totp_test.m` | an `otpauth://` URL saved to an entry gives the RFC 6238 test codes |
| `tests/features/manager_offer_test.m` | a new database's save panel starts in the shared database's folder, one with a file is left alone; the question about Hermit OS Database Manager names the file, says which file would be dropped, and is not asked about the managed one |
| `tests/features/browser_fill_test.m` | what Vault tells Browser: which entries match a site (host or a domain above it, same port; never a lookalike, a shared suffix or an IP address's tail), closest first; nothing while locked; a login or one-time code only for an entry of the site asked about; malformed requests refused |
| `tests/features/open_panel_test.m` | the open panel accepts every type registered for kdb and kdbx, or any file with "Allow all files"; a file's type comes from its contents |
| `tests/ui/ui_check.m` | the database window (with its entry and group inspectors), Settings (every tab), Database Settings (every tab), Password Edit, Password Creator and the welcome window: a real title bar, the database window's toolbar, no overlapping sibling views, no ambiguous layout, release on close, light and dark snapshots in `build/ui` |

## Output

| Path | What |
|---|---|
| `Vault.app` | the app |
| `build/` | objects of Vault's own and the shared sources; the vendored libraries' mirror their source paths under `build/vendor/` |
| `build/include/` | links to each vendored library's headers, by library name |
| `build/app_icon.icns` | the app icon, also the databases' |
| `build/key_file_icon.icns` | the icon of .keyx key files |
| `build/tests/`, `build/test-build/` | test programs, their scratch folders, the scratch build |
| `build/ui/` | interface snapshots from `make test-ui` |

## How the build works

- **Headers.** The vendored libraries import their headers framework-style
  (`<KeePassKit/KeePassKit.h>`) and by bare name. The Makefile links every
  header of a library into `build/include/<Library>` and puts both
  `build/include` and that folder on the include path, so neither form
  needs the library rearranged.
- **Prefix header.** MacPass and DDHotKey relied on an Xcode prefix header
  that imported Cocoa, so every Objective-C file is compiled with
  `-include Cocoa/Cocoa.h`.
- **Warnings.** Vault's code builds with `-Wall -Wextra` and has none.
  Vendored code builds with `-Wall` less a short, checked list of kinds
  upstream raises (deprecations for macOS 10.13 and harmless leftovers),
  listed with reasons in the Makefile.
- **Dependencies.** `-MMD -MP` writes a dependency file per object, so
  editing a header rebuilds what includes it; every object also depends on
  the Makefile.
- **Resources.** `resources/` holds the Info.plist, the entitlements, the
  KeePass entry icons (PDF), the localizations
  (`*.lproj`), the 1024 px app icon (turned into `build/app_icon.icns` by
  the recipe the Hermit OS apps share, `lib/make/app_icon.mk`), and
  `menu_bar_icon.png` (the same chest cropped to its edges, 128 px, for
  the menu bar item). `key_file_icon.png` (1024 px) is
  the key, built into `build/key_file_icon.icns` the same way. The
  Info.plist names an icon file for every document type, `app_icon` for
  .kdbx and .kdb and `key_file_icon` for .keyx (`CFBundleTypeIconFile`, and
  `UTTypeIconFile` on Vault's own types). It must be an icon file:
  with an icon drawn by macOS (`CFBundleTypeIconSystemGenerated`), a file
  whose type MacPass declared kept MacPass's padlock although Vault opened it.
  KeePassKit's strings are copied in as their own `KeePassKit.strings`
  table.
- **Interface.** Every window and view is built in code. Localized text
  comes through `VAULT_UI_STRING(table, key, english)`
  (`src/vault_ui.h`), keyed by the identifiers MacPass's nibs used, so the
  existing translations still apply; a missing translation falls back to
  the English in the code.

## Version

`VERSION` holds the version (0.8.2, MacPass's at the fork) and becomes
`CFBundleShortVersionString` and `CFBundleVersion`.

## Code signing

The bundle is signed with the first "Apple Development" identity in your
keychain, or ad hoc (`-`) if there is none; override with
`make CODESIGN_IDENTITY="…"`. A real identity keeps Accessibility and
Screen Recording grants across rebuilds, as macOS ties them to the bundle
ID and certificate; an ad-hoc signature is tied to one build. Changing the
identity re-signs on the next `make`.

The bundle has the hardened runtime, so that no other program can put a
library of its own into the process that holds the open databases. macOS
enforces that only with System Integrity Protection on: with it off, as the
mods in `mods/` need, a library can still be put into any app. The one
entitlement (`resources/vault.entitlements`) is Apple Events (to open URLs
in a chosen browser). Vault has no keychain entitlements: those
require a provisioning profile, and without one macOS kills the app at
launch. That is why Vault has no Touch ID unlock.

## Platform notes

- Apple silicon and Intel both build; the binary is for the machine
  building it.
- `UIDesignRequiresCompatibility` in the Info.plist turns Liquid Glass off
  on macOS 26.
- Vault and MacPass can be installed side by side: their bundle IDs,
  preferences and document types differ. When both are
  installed, Finder may open `.kdbx` files with MacPass; Vault's open
  panel accepts them either way.
