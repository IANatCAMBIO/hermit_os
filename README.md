<img src="docs/images/the_hermit.jpg" alt="The Hermit tarot card" width="150">

# Hermit OS

Hermit OS is a pseudo-OS for macOS: a suite of small, native, open-source
apps that take the place of the closed-source ones macOS ships with, and
keep you in control of every app and all of its data. It runs on top of
macOS. Nothing is replaced at the system level: you install the apps,
use them instead of Apple's, and your data stays in plain files on your
Mac that you can read, back up and move. A set of optional [mods](#mods)
changes the look of macOS itself.

## Apps

| App | Replaces | Folder |
|---|---|---|
| Notes | Apple Notes | [apps/notes](apps/notes) |
| Tasks | Reminders | [apps/tasks](apps/tasks) |
| Browser | Safari | [apps/browser](apps/browser) |
| Files | Finder | [apps/files](apps/files) |
| Markdown Preview | Quick Look for Markdown | [apps/markdown_preview](apps/markdown_preview) |
| go_fish | the Cmd-Tab app switcher (it switches windows) | [apps/go_fish](apps/go_fish) |
| AppCleaner | dragging apps to the Trash (it also removes the files they leave behind) | [apps/appcleaner](apps/appcleaner) |
| Shepherd | — (the running instances, sessions, context files and backups of Claude Code) | [apps/shepherd](apps/shepherd) |
| Pomodoro | the timers in Clock, for the Pomodoro technique (it logs what you finish on your tasks, and can keep Do Not Disturb on while you work) | [apps/pomodoro](apps/pomodoro) |
| Drives | Google Drive for desktop (it mounts your Google Drive and shared drives as folders) | [apps/drives](apps/drives) |
| Sparrow | the macOS firewall, which only checks incoming connections (it decides which programs may connect out, and shows what they are connected to; a fork of LuLu, with a setup of its own) | [apps/sparrow](apps/sparrow) |
| Audit | — (tells you when startup items, security settings or signatures differ from the baseline you established, and audits the Mac on demand; for a Mac with System Integrity Protection off) | [apps/audit](apps/audit) |
| Vault | Passwords (a KeePass-compatible fork of MacPass) | [apps/vault](apps/vault) |
| Solitaire | — | [apps/solitaire](apps/solitaire) |
| Santa Cam | — (photographs Santa Claus when he moves in front of the camera) | [apps/santa_cam](apps/santa_cam) |
| Hermit OS Database Manager | — (the menu bar app that owns the database Notes, Tasks, Browser and Pomodoro share) | [apps/hermit_db](apps/hermit_db) |

Shared code lives in [lib/](lib): `shared_data`, the one SQLite database
module Notes, Tasks, Browser, Pomodoro, Files, Vault, Audit and the Database Manager compile
in, `shared_ui`, the interface pieces the apps share, `vault_fill`, what
Browser and Vault say when Browser fills a sign-in from Vault,
`vault_proof`, how Vault tells the Database Manager which files it found
sound, and `make`,
the Makefile fragments they include: `app.mk` (building, signing,
installing and checking an app), `tweak.mk` (the same for a mod),
`app_icon.mk` (the icon), `draw_icon.mk` (an icon drawn by a program, with
`icon_draw`) and `cert.mk` (a signing certificate of an app's own). `test` is
the harness every test program uses.

Each app has its own README (what it does, first run, uninstalling), and
in its `docs/` folder its build notes (BUILD.md) and a USER_GUIDE.md with
the full reference. [docs/PORTING.md](docs/PORTING.md)
is what moving the suite to another toolkit would take.

## Your data: two databases

| Database | Holds | Where it is |
|---|---|---|
| The shared database | notes, tasks, Browser's data and Audit's System Baseline, in one SQLite file | `~/Library/Application Support/Hermit OS/shared_data.db` |
| The Vault database | your passwords, in a KeePass file (`.kdbx`) encrypted with your master password | wherever you save it; Vault suggests `~/Library/Application Support/Hermit OS/` |

They are kept apart on purpose: Vault never writes a password to the shared
database, and any KeePass app can open the Vault one. Hermit OS Database Manager looks
after both. It checks them at launch and daily, makes daily backups (the
Vault file only when it has changed) and restores them. The apps' settings are
backed up with the shared database.

It never asks for your master password. It checks from the outside that the
Vault file is complete, and its backups are copies that stay encrypted.
Vault, which has the key, verifies the contents of a KDBX 4 file each time it
unlocks or saves it, and records the file's fingerprint and the result in
the shared database so that the Database Manager can show them. If you use a
key file, back it up yourself: the Database Manager does not, and the
passwords cannot be opened without it.

The [Database Manager's guide](apps/hermit_db/docs/USER_GUIDE.md#the-vault-database)
has the details, including a copy to read on your phone.

## Mods

The mods bring back the look macOS had before macOS 26 (Tahoe). They are
optional: no app needs them, and `make install` does not install them.

**Most of them need System Integrity Protection (SIP) turned off**, which
makes the Mac less safe. [docs/DISABLING_SIP.md](docs/DISABLING_SIP.md) says
what that means, how to do it and how to undo it. The cursors and the
window-corner settings work with SIP on.

| Mod | What it does | Needs SIP off and Ammonia |
|---|---|---|
| [classic_cursor](mods/classic_cursor) | puts the cursors of macOS 15 and earlier back | no |
| [Window corners](mods/README.md#window-corners) | gives every window the same, smaller corner radius (5 points unless you choose another), with two macOS settings | no |
| [classic_titlebar](mods/classic_titlebar) | opaque title bars with centered titles, in the apps you list | yes |
| [firefox_titlebar](mods/firefox_titlebar) | centers the window title in Firefox | yes |
| [liquid_glass_off](mods/liquid_glass_off) | turns Liquid Glass off in the apps you list | yes |
| [window_corners](mods/window_corners) | sets the corner radius by injection instead; only needed for fully square corners, and not installed by default | yes |

The last four are tweaks: small libraries that
[Ammonia](mods/ammonia), a tweak loader, puts into other apps as they
start. This repository has its own modified copy of Ammonia.
[Installing the mods](#installing-the-mods) is below, and
[mods/README.md](mods/README.md) covers choosing the apps a tweak applies
to, turning one off and uninstalling.

## Installation

### Prerequisites

- macOS 14 (Sonoma) or later
- Xcode Command Line Tools: `xcode-select --install`
- SQLite, GLib and pkgconf, from MacPorts or Homebrew (below)
- Python 3.9 or later (only for the Database Manager's agent-skill tests)

Use one package manager for every app: they share one database and must
all link the same SQLite.

**MacPorts** (recommended; what Hermit OS is developed with). Install
[MacPorts](https://www.macports.org), then:

```sh
sudo port install sqlite3 glib2 pkgconf
export PATH=/opt/local/bin:$PATH
```

**Homebrew** (the alternative). Install [Homebrew](https://brew.sh), then:

```sh
brew install sqlite glib pkgconf
export PATH="$(brew --prefix)/bin:$PATH"
export PKG_CONFIG_PATH="$(brew --prefix sqlite)/lib/pkgconfig"
```

Do not skip `PKG_CONFIG_PATH`. Homebrew keeps its SQLite out of the default
search path, and without that line the build picks up the one that comes
with macOS: most apps link it without a word, and Files, Vault and Audit do
not build. To check, `pkg-config --libs sqlite3` should print a path inside Homebrew's
folder.

The `export` lines last for one shell. Run them again, or put them in
`~/.zshrc`, before building in a new one.

### Build and install

```sh
git clone https://github.com/IANatCAMBIO/hermit_os.git
cd hermit_os
make install
```

`make install` builds every app and copies it to `~/Applications`, or for
Sparrow `/Applications` (no `sudo`). A running copy is asked to quit first and reopened
afterwards. To build or install one app, run `make` or `make install` in
its folder.

Sparrow comes last. It needs a certificate, made once with `make cert` in its
folder, and System Integrity Protection off to work. Without the certificate
`make install` ends with an error that says so, with every other app
installed. See [its README](apps/sparrow/README.md).

Audit has a second part, a helper that runs as root. `make install` leaves it
out; [its README](apps/audit/README.md) has the steps.

### First run

Start **Hermit OS Database Manager** (`~/Applications/hermit_db.app`)
first. It creates the shared database at
`~/Library/Application Support/Hermit OS/shared_data.db` and looks after
it (backups, integrity checks). Notes, Tasks and Browser only open that
file; they say so and quit if it is missing. Turn on **Start at login** in
its window so it is always running.

For your passwords, open **Vault** and make a database (File ▸ New Database)
or open the KeePass file you already have. When you first save a new one,
Vault asks whether the Database Manager should monitor it. For a file you
already had, or if you said no, choose it in the Database Manager under
**Settings ▸ Vault ▸ Choose Database…**: until then it is neither checked
nor backed up.

Then open the other apps from `~/Applications`. Each app's README covers
its own first run and settings.

### Installing the mods

Two of them need nothing else, neither Ammonia nor `sudo`:

```sh
make -C mods/classic_cursor install install-agent   # the cursors, now and at every login
make -C mods install-corners                        # the window corners
```

`classic_cursor` is signed with an Apple Development certificate from your
keychain; its [README](mods/classic_cursor/README.md) has the details.

The tweaks need macOS 26 on Apple silicon and Ammonia. **Ammonia lowers the
Mac's security**: System Integrity Protection has to be off, and its
installer turns library validation off for the whole system. If you accept
that:

1. Turn SIP off: [docs/DISABLING_SIP.md](docs/DISABLING_SIP.md).
2. Install Ammonia as [mods/ammonia/README.md](mods/ammonia/README.md) says,
   and restart.
3. Install the mods:

   ```sh
   make install-mods
   ```

That installs the window corners, `classic_cursor` (without its login item)
and every tweak but `window_corners`, asking for your password where it
needs `sudo`. Relaunch an app to see the change in it.

### Configuration

- **Where the data lives**: `~/Library/Application Support/Hermit OS/`
  (the shared database, its backups and the apps' own files; `run/` holds
  only locks and sockets). Sparrow's rules, which are the whole Mac's, are in
  `/Library/Application Support/Hermit OS/Sparrow`, and Santa Cam's pictures in
  `~/Pictures/Santa Cam`. To keep the
  database elsewhere, quit the apps, move it, and write its absolute path
  as the one line of `~/Library/Application Support/Hermit OS/location`;
  every app follows that file. The backup folder is chosen in the Database
  Manager's window. Vault suggests this folder for a new database, but
  you can save it anywhere; its backups go to the same backup folder.
- **Per-app settings** are in each app's Settings window and in the macOS
  preferences domain `io.camb.hermit.<app>`.
- **Which apps a tweak applies to** is a list of names beside each
  installed tweak; see
  [mods/README.md](mods/README.md#choosing-which-apps-a-tweak-applies-to).

### Migrating from camb.io

The apps were earlier released one by one under the camb.io name. To move
a Mac that runs those versions:

1. Quit every camb.io app, including camb.io Database Manager in the menu
   bar.
2. Run `make cert` in `apps/sparrow`: the migration does not start without
   that certificate.
3. Run `make migrate` from this folder. It moves
   `~/Library/Application Support/camb.io` to `.../Hermit OS`, copies each
   app's preferences, cookies and saved state from its old `com.cambio.*`
   bundle id to the new `io.camb.hermit.*` one, copies Browser's saved cards
   to the new Keychain service, installs the new apps, and keeps Browser,
   Files and Markdown Preview as your defaults. It prints what is left to do
   by hand: macOS privacy permissions and login items are tied to the old
   ids, so you allow them again.
4. Once every app works, remove the old copies:

   ```sh
   for d in com.cambio.browser com.cambio.files com.cambio.markdown_preview \
            com.cambio.notes com.cambio.tasks com.cambio.db com.local.gofish \
            io.camb.solitaire; do defaults delete "$d" 2>/dev/null; done
   security delete-generic-password -s com.cambio.browser.card   # once per saved card
   ```

## Contributing

Pushes go to `IANatCAMBIO/hermit_os` only. After cloning, run `make hooks`:
its pre-push hook refuses a push to any other remote, or with commits
authored or committed by anyone other than IANatCAMBIO.

## License

The apps, libraries and the mods other than Ammonia are
under the BSD 3-Clause license ([LICENSE](LICENSE)). Vault is a fork of
MacPass: the code that comes from MacPass stays under MacPass's own
license, GPL 3.0
([apps/vault/LICENSE.macpass](apps/vault/LICENSE.macpass)), and vendored
libraries keep theirs. Sparrow is a fork of LuLu, whose code stays under
GPL 3.0 too ([apps/sparrow/LICENSE.lulu](apps/sparrow/LICENSE.lulu)).
Pomodoro's ticking sound keeps the terms it was published with
([apps/pomodoro/README.md](apps/pomodoro/README.md#license)). Ammonia, in
[mods/ammonia](mods/ammonia), is a modified copy of a project that publishes
no license; see its [NOTICE](mods/ammonia/NOTICE.md).
