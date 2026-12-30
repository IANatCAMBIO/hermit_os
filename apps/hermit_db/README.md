# Hermit OS Database Manager

Hermit OS Database Manager is the small menu bar app that owns the one SQLite file
the [Notes](../notes) and [Tasks](../tasks) apps share. It creates that
database when there is none, adopts it when there is, checks its
integrity at launch and daily, and makes the daily verified backups.
Neither app does any of that any more: they open the file it looks after,
and say so if it is not there.

Point it at your [Vault](../vault) database too, the KeePass file your
passwords are in, and it looks after that the same way: checked, backed
up and restorable, without its master password. The repository also holds the
**hermit_data agent skill** ([skill/](skill/README.md)): how an AI agent
reads and changes that same database directly and safely.

It replaces nothing of Apple's. It exists so that the database has one
keeper, whether or not Notes or Tasks happens to be running.

## Quickstart

**Prerequisites**

- macOS 14.0 (Sonoma) or later
- Xcode Command Line Tools: `xcode-select --install`
- SQLite and pkgconf: `sudo port install sqlite3 pkgconf` with MacPorts, or
  `brew install sqlite pkgconf` with Homebrew, which also needs the two
  `export` lines in the [Hermit OS README](../../README.md#prerequisites).
  Use the same one for every Hermit OS app, so that every process on the one
  file runs one SQLite

**Clone and build.** The app compiles in the `shared_data` module (the
database itself) and `shared_ui` (the interface parts all the apps have in
common), both from `lib/` in the Hermit OS repository:

```sh
git clone https://github.com/IANatCAMBIO/hermit_os.git
cd hermit_os/apps/hermit_db
make install
```

`make install` builds the bundle and copies it to
`~/Applications/hermit_db.app` (per-user; no `sudo`), and symlinks
the agent skill to `~/.claude/skills/hermit_data`, where Claude Code
finds it. Re-running it replaces the previous copy, stopping and
restarting a running one.

| Command | What it does |
|---|---|
| `make` | build `hermit_db.app` in this app's folder |
| `make run` | build, then run the daemon on a sandbox database under `dev/data` |
| `make install` | build, then install to `~/Applications`; install the skill |
| `make test` | release checks: a warning-free build, the core tests, the daemon's passes, the window check, and the skill's tests |
| `make clean` | remove `build/` and the bundle |

See [BUILD.md](docs/BUILD.md) for the toolchain, dependencies and test targets.

## First run

Launch `hermit_db.app` from `~/Applications`. The lantern appears in the
menu bar; there is no Dock icon and no window until you click it.

**The database.** On its first run the app looks for the shared database
at `~/Library/Application Support/Hermit OS/shared_data.db`. If one is
there — made by an earlier Notes or Tasks — it is adopted as it stands.
If none is, a complete, empty one is created there. Nothing is asked.
Install and start Hermit OS Database Manager **before** Notes or Tasks: each of
them now refuses to run until the database exists.

**What it does from then on.** At launch, and once a day, it runs
SQLite's integrity check against the file and tells you only if
something is wrong. Every minute it asks whether a backup is due under
the policy stored in the database (on by default: daily, keeping the
newest 2) and makes one when it is: a verified copy under
`~/Library/Application Support/Hermit OS/backups/`, or a folder you choose.

**The Vault database.** When you save a new database in Vault, it asks
whether this app should monitor it; say yes and there is nothing more to
do. For one you already have, open **Settings ▸ Vault**, press
**Choose Database…** and pick the `.kdbx` file you already use. It stays
where it is; the app records its path, checks it, and makes a first
backup at once. If the file is in iCloud Drive, macOS may ask once whether
the app may read files there.

**Start at login.** A keeper that is not running makes no backups. The
checkbox in **Settings > General** (or System Settings ▸ General ▸ Login Items)
registers the app as a login item. macOS may ask you to allow it the
first time.

**Code signing.** The build signs with your first "Apple Development"
certificate if you have one, else ad hoc. Nothing here needs a privacy
grant, so either works.

**One copy per database.** A second copy started on the same file quits
with a notice: a lock file in the `run` folder beside the database says who has it.

## Uninstalling

Everything is reversible.

1. Turn off starting at login in **Settings > General**, or
   remove Hermit OS Database Manager under System Settings ▸ General ▸ Login Items.
2. Quit it from the lantern's menu (right-click or ⌃-click ▸ Quit).
3. Delete `~/Applications/hermit_db.app`.

The database, its backups, the Vault database's backups and the `run` folder
stay in `~/Library/Application Support/Hermit OS/`; Notes and Tasks keep using the
database. Delete that folder only if you mean to lose every note and task,
and the Vault backups. The Vault database itself is not in it.

## Features

- **One keeper for the shared file** — creates the database Notes and
  Tasks share when there is none, adopts it when there is, and holds the
  only lock on being its keeper.
- **Integrity checked without being asked** — `PRAGMA integrity_check` and
  `PRAGMA foreign_key_check`, plus the cross-table rules the two apps rely
  on, at launch and daily; **Check Databases Now** runs them now. A problem is shown
  the moment it is found.
- **Daily verified backups** — `VACUUM INTO` copies, verified before they
  count, named in UTC, the oldest removed only after a new one is good;
  the policy lives in the database itself.
- **Every app's settings** — Files' bookmarks, go_fish's rules, Solitaire's
  scores and the rest are archived with each backup, and can be put back.
- **Restore in place, with a way back** — choose a backup and it becomes
  the database at the same path; the file it replaces is backed up and
  moved, untouched, into a `pre-restore-…` folder, and the restore stops
  if Notes, Tasks or Browser still has the file open.
- **The Vault database too** — any KeePass file, wherever it is (iCloud
  Drive included): its structure checked for truncation and damage, its contents known to be
  sound when Vault has verified those very bytes, copied
  still encrypted only when it has changed, restored with the replaced file
  kept, and never opened: no password is asked for.
- **A fingerprint on demand** — the file's size and SHA-256 as it stands,
  copyable, comparable with `shasum -a 256` or with a backup.
- **Who has the database open** — every process holding the file, by
  name and pid, and a plain account of what a crash can leave behind
  (nothing that is a connection: log content, a backup claim, an
  unfinished backup folder).
- **Out of the way** — a lantern in the menu bar, its window under it.
- **An agent skill for the same file** — `skill/` is the `hermit_data`
  skill: the schema, the note format, tested SQL recipes, first aid, and
  Python scripts that change notes and action items exactly as the apps
  do, so an AI agent manages notes and tasks through the database rather
  than through the apps. See [skill/README.md](skill/README.md).

The full reference is in [USER_GUIDE.md](docs/USER_GUIDE.md).

## License

BSD 3-Clause. See [LICENSE](../../LICENSE).
