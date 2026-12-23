<p align="center">
  <img src="docs/images/the_hermit.jpg" alt="The Hermit tarot card" width="150">
</p>

# Hermit OS

Hermit OS is a pseudo-OS for macOS: a suite of small, native, open-source
apps that take the place of the closed-source ones macOS ships with, and
keep you in control of every app and all of its data. It runs on top of
macOS. Nothing is replaced at the system level: you install the apps,
use them instead of Apple's, and your data stays in plain files on your
Mac that you can read, back up and move.

| App | Replaces | Folder |
|---|---|---|
| Notes | Apple Notes | [apps/notes](apps/notes) |
| Tasks | Reminders | [apps/tasks](apps/tasks) |
| Browser | Safari | [apps/browser](apps/browser) |
| Files | Finder | [apps/files](apps/files) |
| Markdown Preview | Quick Look for Markdown | [apps/markdown_preview](apps/markdown_preview) |
| go_fish | the Cmd-Tab app switcher (it switches windows) | [apps/go_fish](apps/go_fish) |
| AppCleaner | dragging apps to the Trash (it also removes the files they leave behind) | [apps/appcleaner](apps/appcleaner) |
| Vault | Passwords (a KeePass-compatible fork of MacPass) | [apps/vault](apps/vault) |
| Solitaire | — | [apps/solitaire](apps/solitaire) |
| Hermit OS Database Manager | — (the menu bar app that owns the database Notes, Tasks and Browser share) | [apps/hermit_db](apps/hermit_db) |

Shared code lives in [lib/](lib): `shared_data`, the one SQLite database
module Notes, Tasks, Browser and the Database Manager compile in, and
`shared_ui`, the interface pieces the apps share, `vault_fill`, what
Browser and Vault say when Browser fills a sign-in from Vault,
`vault_proof`, how Vault tells the Database Manager which files it found
sound, and `make`,
the Makefile fragments they include: `app.mk` (building, signing,
installing and checking an app), `tweak.mk` (the same for a mod) and
`app_icon.mk` (the icon). `test` is the harness every test program
uses. [mods/](mods) holds
optional system tweaks (a classic cursor, title bar and window-corner
tweaks) and a vendored copy of the Ammonia tweak loader they run under.

Each app has its own README (what it does, first run, uninstalling), and
in its `docs/` folder its build notes (BUILD.md) and, for the larger ones,
a USER_GUIDE.md with the full reference. [docs/PORTING.md](docs/PORTING.md)
is what moving the suite to another toolkit would take.

## Installation

### Prerequisites

- macOS 14 (Sonoma) or later
- Xcode Command Line Tools: `xcode-select --install`
- [MacPorts](https://www.macports.org) with SQLite, GLib and pkgconf:

  ```sh
  sudo port install sqlite3 glib2 pkgconf
  ```

- Python 3.9 or later (only for the Database Manager's agent-skill tests)

### Build and install

```sh
git clone https://github.com/IANatCAMBIO/hermit_os.git
cd hermit_os
export PATH=/opt/local/bin:$PATH   # MacPorts pkg-config
make install
```

`make install` builds every app and copies it to `~/Applications`
(per user; no `sudo`). A running copy is asked to quit first and reopened
afterwards. To build or install one app, run `make` or `make install` in
its folder.

### First run

Start **Hermit OS Database Manager** (`~/Applications/hermit_db.app`)
first. It creates the shared database at
`~/Library/Application Support/Hermit OS/shared_data.db` and looks after
it (backups, integrity checks). Notes, Tasks and Browser only open that
file; they say so and quit if it is missing. Turn on **Start at login** in
its window so it is always running.

Then open the other apps from `~/Applications`. Each app's README covers
its own first run and settings.

### Configuration

- **Where the data lives**: `~/Library/Application Support/Hermit OS/`
  (the shared database, its backups and every app's own files; `run/` holds
  only locks and sockets). To keep the
  database elsewhere, quit the apps, move it, and write its absolute path
  as the one line of `~/Library/Application Support/Hermit OS/location`;
  every app follows that file. The backup folder is chosen in the Database
  Manager's window.
- **Per-app settings** are in each app's Settings window and in the macOS
  preferences domain `io.camb.hermit.<app>`.
- **The mods** need System Integrity Protection off and Ammonia installed;
  see [mods/README.md](mods/README.md) and `make install-mods`.

### Migrating from camb.io

The apps were earlier released one by one under the camb.io name. To move
a Mac that runs those versions:

1. Quit every camb.io app, including camb.io Database Manager in the menu
   bar.
2. Run `make migrate` from this folder. It moves
   `~/Library/Application Support/camb.io` to `.../Hermit OS`, copies each
   app's preferences, cookies and saved state from its old `com.cambio.*`
   bundle id to the new `io.camb.hermit.*` one, copies Browser's saved cards
   to the new Keychain service, installs the new apps, and keeps Browser,
   Files and Markdown Preview as your defaults. It prints what is left to do
   by hand: macOS privacy permissions and login items are tied to the old
   ids, so you allow them again.
3. Once every app works, remove the old copies:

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
libraries keep theirs. Ammonia, in
[mods/ammonia](mods/ammonia), is a modified copy of a project that publishes
no license; see its [NOTICE](mods/ammonia/NOTICE.md).
