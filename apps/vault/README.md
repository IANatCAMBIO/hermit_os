# Vault

Vault is a password manager for macOS that keeps your passwords in a
KeePass database (`.kdbx`), the open format KeePassXC, KeePass and
Strongbox read too, in a file you choose, synced however you like. It
replaces Apple's Passwords app and iCloud Keychain. It is the Hermit OS
fork of [MacPass](https://github.com/MacPass/MacPass): native AppKit,
fully open source, and built with a plain Makefile.

Unlike Passwords, Vault types your sign-ins into any app, not just
Safari (Auto-Type, ⌃⌥M), and fills them in
[Browser](../browser/README.md) with no extension.

## Quickstart

**Prerequisites**

- macOS 14.0 (Sonoma) or later
- Xcode Command Line Tools: `xcode-select --install`
- SQLite and pkgconf: `sudo port install sqlite3 pkgconf` with MacPorts, or
  `brew install sqlite pkgconf` with Homebrew, which also needs the two
  `export` lines in the [Hermit OS README](../../README.md#prerequisites).
  Use the same one for every Hermit OS app

SQLite is only for telling Hermit OS Database Manager that your database was
found sound; your passwords are never in it. It is linked in whole, so the
built app runs without MacPorts or Homebrew. The other libraries Vault needs
are in `vendor/`, compiled in from source.

**Clone and build.** Vault compiles in shared modules from `lib/` in the
Hermit OS repository:

```sh
git clone https://github.com/IANatCAMBIO/hermit_os.git
cd hermit_os/apps/vault
make install
```

`make install` builds the bundle and copies it to
`~/Applications/Vault.app` (per user; no `sudo`). If Vault is running, it
is quit first and reopened afterwards.

| Command | What it does |
|---|---|
| `make` | build `Vault.app` in this folder |
| `make run` | build, then launch |
| `make install` | build, then install to `~/Applications` |
| `make test` | release checks: a warning-free build, unit, feature and interface tests |
| `make clean` | remove `build/` and the bundle |

See [BUILD.md](docs/BUILD.md) for the toolchain, the vendored libraries and
the test targets.

## First run

Launch Vault from `~/Applications`, or with `make run`. The welcome window
offers your recent databases; File ▸ New Database (⌥⌘N) makes a new one,
File ▸ Open (⌘O) opens an existing `.kdbx` or `.kdb` file.

The first time you save a new database, the save panel starts in
`~/Library/Application Support/Hermit OS`, beside the data the other Hermit
OS apps share; choose another folder if you like. Vault then asks whether
[Hermit OS Database Manager](../hermit_db/README.md) should monitor the file:
check it daily and back it up, without your master password. For a database
you already had, choose it there, under Settings ▸ Vault.

Vault asks for nothing until you use a feature that needs it:

- **Accessibility** — for Auto-Type, which types a sign-in into another
  app. macOS asks the first time; grant it in System Settings ▸ Privacy &
  Security ▸ Accessibility.
- **Screen Recording** — also for Auto-Type: Vault reads the title of the
  frontmost window to pick the entry that matches, and without it nothing
  matches. Window ▸ Autotype Doctor shows what is granted and opens the
  right pane.
- **Notifications** — to report an Auto-Type that found no match or is
  missing a permission, and a database merged with changes from disk.
- **Automation** — when you open an entry's URL in a chosen browser.

**Code signing.** The build signs with your first "Apple Development"
certificate if you have one (`security find-identity -v -p codesigning`),
so the grants survive rebuilds and `make install`. Without one it signs
ad hoc, and macOS asks again after each install.

Vault changes nothing outside its own files. If MacPass or another
KeePass app is installed, it may still be the app Finder opens `.kdbx`
files with; Vault opens them from File ▸ Open either way.

## Uninstalling

1. Quit Vault and delete `~/Applications/Vault.app`.
2. Optionally remove its settings, and the plugins of an earlier version:
   `defaults delete io.camb.hermit.vault` and
   `~/Library/Application Support/Vault`.

Your databases are ordinary files wherever you saved them; uninstalling
never touches them, and any KeePass app opens them.

## Features

Compared with Apple's Passwords:

- **Your file, your format** — a KeePass database in a file you choose,
  readable by KeePassXC, KeePass, Strongbox and other KeePass apps on any
  platform, encrypted with AES-256, ChaCha20 or Twofish, its key derived
  with Argon2. New databases use the current format (KDBX 4, Argon2id),
  and Vault offers to upgrade an older one when you open it. One button
  in Settings makes Vault the app for every KeePass file.
  No account, no cloud of Vault's own
- **Auto-Type into any app** — a global shortcut types the matching
  entry's user name and password into the frontmost app, following a
  sequence you can edit per entry, with window matching and pick-characters
  for sites that ask for "the 3rd and 7th character"
- **Fills Browser's sign-in forms** itself, with no extension or account
- **Key files** as well as, or instead of, a master password
- **One-time codes (TOTP)** stored with the entry, shown with a countdown
- **Everything KeePass keeps**: groups, custom fields, file attachments,
  tags, entry history, expiry dates, field references and templates
- **Stays in the menu bar** — Minimize hides a window into a chest in the
  menu bar instead of the Dock, and Vault leaves the Dock while no window is
  open; click the chest to hide or show it (optional, on by default).
  Closing a window can keep its database unlocked there (off by default)
- A password generator with an entropy meter, and search across every field
- Locks on idle, sleep or screen sleep; clears copied passwords after a
  delay

Everything in detail, including Auto-Type, keyboard shortcuts and every
preference, is in [USER_GUIDE.md](docs/USER_GUIDE.md).

## License

BSD 3-Clause, with the rest of Hermit OS ([LICENSE](../../LICENSE)),
copyright © 2026 Ian Campbell. Vault is a fork of MacPass, and the code
that comes from MacPass stays under its license, GPL 3.0
([LICENSE.macpass](LICENSE.macpass)), copyright © 2012-2026 Michael Starke
(HicknHack Software GmbH) and the MacPass contributors. The vendored
libraries keep their own licenses (KeePassKit's is GPL 3.0); see
[vendor/README.md](vendor/README.md).
