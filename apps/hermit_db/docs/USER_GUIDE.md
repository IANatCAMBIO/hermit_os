# Hermit OS Database Manager — user guide

Everything after [README.md](../README.md) has you installed. Building it is
in [BUILD.md](BUILD.md).

- [The lantern and its menu](#the-lantern-and-its-menu)
- [The window](#the-window)
- [Settings](#settings)
- [Connections](#connections)
- [The integrity check](#the-integrity-check)
- [Backups](#backups)
- [Restoring a backup](#restoring-a-backup)
- [The Vault database](#the-vault-database)
- [Where things are](#where-things-are)
- [Starting at login](#starting-at-login)
- [Running from the source tree](#running-from-the-source-tree)

## The lantern and its menu

The lantern in the menu bar is the whole of the app's presence. A **left
click** opens the window under it, in front of every other app, or closes
it when it is on screen, even behind another app's window. A
**right click** (or ⌃-click) opens the menu:

| Item | Does |
|---|---|
| Show Database Window | the window, under the lantern |
| Check Databases Now (⌘R) | the integrity check of both databases, now, and their sizes and SHA-256 read again |
| Back Up Now (⌘B) | one backup pass of each database, whatever the schedule |
| Restore from Backup… | the window, then the choice of a backup (see [Restoring a backup](#restoring-a-backup)) |
| Settings… (⌘,) | the backups' schedule and folder, the Vault database, and starting at login (see [Settings](#settings)) |
| About Hermit OS Database Manager | the About panel: version and build date |
| Quit Hermit OS Database Manager | stops the daemon: no backups or checks until it runs again |

The shortcuts work while one of the app's windows is in front.

Hovering the lantern shows the latest event: the last backup made, the last
check's verdict, or why the last pass failed.

## The window

The toolbar has Check Databases Now, Back Up Now, Restore from Backup… and, at
the right, Settings…. A wider window shows long paths on fewer lines; its
height is its content's.

**Shared Data | Vault**, the switch under the plate, says which database
the plate is about: the one Notes, Tasks and Browser share, or
Vault's (see [The Vault database](#the-vault-database)). Backups and
Connections cover both and stay as they are.

**The plate** states facts about the file and never changes it:

| Line | Meaning |
|---|---|
| Health | the light and the verdict of the last integrity check, and when it was made: green for one that ran and passed, red for one that found problems or could not run, grey before any check. The tooltip has the findings. |
| Current database | the file's path; **copy** puts it on the clipboard |
| Data | how many notes (not in the Trash), tasks (not deleted) and tags it holds |
| Size on disk | the file's size, free pages included |
| SHA-256 | the file's fingerprint as it stands, shortened; the tooltip and **copy** have the whole of it. A database in use changes with the next edit, so this moves. |

**Backups** has three lines:

| Line | Meaning |
|---|---|
| When | how often backups are made, as set in Settings: *Backs up once every day @ 13:24*. The interval counts from the last pass, so the time is that pass's and moves when you use Back Up Now or the app was not running when one was due. Only a schedule of whole days shows a time. |
| Where | the folder the copies go to, with a warning when it is inside the folder of either database |
| Recovery Point | for each database, when the last backup was made, and why the last pass failed if it did |

**Connections** lists, under each database's name, who has it open and what
a crash left behind (see [Connections](#connections)).

## Settings

**Backups.** *Back up both databases automatically* is the master switch for
the one schedule, which covers both databases. *Every _n_ minutes, keeping _m_
of each* sets the interval (0 backs up only on Back Up Now) and the retention
(at least 1). *Change Folder…* picks where the copies go. These three are off
while automatic backups are, and all of them while the shared database is
closed (during its restore).

**Vault.** Names the file that is the Vault database. *Choose Database…*
picks it and *Stop Managing* forgets it (see
[The Vault database](#the-vault-database)).

**General.** *Start Hermit OS Database Manager at login* registers the app as a
login item (see [Starting at login](#starting-at-login)).

Every control writes through at once: the backup policy goes into the
database's own `shared_settings` table, so it holds wherever that file is
opened.

## Connections

**Shared Data** lists every process of yours that has the database file,
or its write-ahead log, open right now: Notes, Tasks, this app, an
agent's `python3` or `sqlite3`, each with its process id. It is found by
looking through the open files of your processes (libproc), refreshed
every few seconds while the window is up. Other users' processes cannot
be seen.

**There are no orphaned connections.** An SQLite connection is nothing
but open files and advisory locks inside one process; when that process
crashes, macOS closes the files and releases the locks, and the next
opener recovers the file from its journal. So the list above is the
whole truth about who is connected. What a crash or an interruption
*can* leave behind, a line under the list reports:

| Left behind | Meaning | What happens |
|---|---|---|
| write-ahead log content | edits committed but not yet folded into the main file (`shared_data.db-wal`) | the next writer folds them in; nothing to do |
| a backup claim | a backup pass claimed its turn (`backup_claim_at`) and never wrote `backup_last_at` | ignored once ten minutes old; a live one may belong to a pass in another process |
| an unfinished backup folder | `.in-progress-…` in the backup folder, from a pass that died mid-copy | swept by the next pass once it is an hour old |

When there is nothing, there is no such line. An unfinished backup folder is
reported under Shared Data, as both databases use the one folder.

## The integrity check

The check is the shared module's (`shared_db_check`): `PRAGMA
integrity_check`, `PRAGMA foreign_key_check`, the two stamps that mark
the file as a shared database, WAL mode, and the cross-table rules Notes
and Tasks rely on (every action-item link names a note and a task, the
uid counter is ahead of every uid, no subtask of a subtask, every tag is
carried by something, all three change counters exist).

It runs at launch, once a day while the app is running, and on
**Check Databases Now**. It runs on a read-only connection
of its own and writes nothing: a verdict stamped into the file would make
the check change the file it measured, and the fingerprint beside it
move. So the verdict lives in memory for the life of the process and
does not survive a restart — the plate says "Not checked" until the
launch check lands.

A check that finds problems, or cannot run, is shown in a panel at once,
whoever asked for it. One that passes shows on the plate and in
the lantern's tooltip.

## Backups

Backups are on by default: once a day, keeping the newest 2. When nothing
has changed since the newest backup no copy is made, so the two kept are
two different states of your data.
Every minute the daemon asks the database whether one is due under the
policy stored in it; the pass itself is the shared module's:

1. a `VACUUM INTO` copy is written inside a private `.in-progress-…`
   directory in the backup folder;
2. it is verified (`integrity_check` and both stamps on a read-only
   connection);
3. only then is it linked to its final name,
   `shared_data-YYYYMMDD-HHMMSSZ.db` — the time in **UTC**, so names sort
   across daylight-saving changes; `_01`…`_99` before `.db` when that
   second is taken;
4. only then are the oldest backups beyond the retention removed — and
   only files named like a backup.

The backup made before an update changes the database's structure is named
`shared_data-before-update-….db`. The newest 2 of those are kept as well,
and ordinary backups never push them out.

A crash leaves at most an `.in-progress-…` directory, which the next pass
sweeps once it is an hour old. The database and its `-wal` / `-shm`
files are never deleted or truncated, and never `VACUUM`ed in
place.

**Where they go.** The folder chosen with Change Folder…, else `backups/`
in the directory of the database file (for the default file,
`~/Library/Application Support/Hermit OS/backups/`). The window warns when
the folder is beside the database: those copies are real backups, but a
disk that takes the database takes them too. Point them at a disk the
database does not live on.

**The apps' files.** With each backup of the shared database goes an
archive, `hermit_files-….tgz`, in the same folder and as many kept: the
settings of every Hermit OS app, Notes' record of the copies it keeps in Apple
Notes, and Browser's open tabs, downloads list and plugins. Browser's filter
lists, compiled rules and site icons are left out: it fetches or makes them
again.

Notes and Tasks keep their settings in files. The other apps' are in macOS's
user defaults: Files' bookmarks, go_fish's rules, Solitaire's high scores and
where windows were, among them. They are in the archive's `preferences`
folder, one `.plist` for each app. Three are left out, and a restore does not
touch them: whether Files has taken Finder's place, what macOS was set to
before it did, and which key file Vault remembers for a database. Sparrow's
firewall rules (its own export has them) and what is in the Keychain are not
settings, and not in it.

An archive is made only with a backup of the shared database, so a change of
settings alone waits for the next one. **Back Up Now** always makes both.

**What the database records.** `backup_last_at` (the last verified copy),
`backup_same_at` (when a pass last found nothing new to copy),
`backup_last_error` (why the last pass failed — also set when a copy was
made but old ones could not be removed), and a ten-minute claim
(`backup_claim_at`) so that two processes polling at once make one
backup. The policy keys are `backup_enabled`, `backup_interval_min`,
`backup_keep` and `backup_dir`.

## Restoring a backup

**Restore from Backup…** puts back any of the backups: it tells by the file you
choose whether that is the shared data, the Vault database
([its own rules](#the-vault-database)) or the apps' files, and asks before
it does anything.

**The apps' files** (`hermit_files-….tgz`): quit every Hermit OS app but this
one first. A running app would write its own settings back, so the restore is
refused while one runs, and names it. What is there now is kept in a
`pre-restore-files-…` folder beside the database, which nothing deletes. An
app that has no settings in the archive keeps those it has.

**The shared data:** **Restore from Backup…**, in the toolbar or the lantern's
menu, replaces the database with a copy you choose, in place: the file
keeps its path, so Notes, Tasks and Browser open the restored data
without being pointed anywhere.

1. Quit Notes, Tasks and Browser.
2. Choose **Restore from Backup…**, then a file. The panel opens in the backup
   folder; the names carry the time in UTC, the Date Modified column in
   local time. Any shared database file will do, including one a restore
   moved aside.
3. Confirm. The panel says when the copy was made: anything changed
   since then is not in it.

What happens, in order:

1. the chosen file is checked (it must be a shared database this build
   can open or migrate, and pass `integrity_check`) and copied beside the
   database;
2. the current database is backed up as usual, so it is the newest file
   in the backup folder — restoring that is the way back;
3. the backup settings (on/off, folder, interval, how many to keep, when
   the last was made) are carried into the copy, so backups go on where
   and as they did;
4. the copy is verified, and the app looks one last time for any process
   with the database open; if Notes, Tasks or Browser is still running the
   restore stops there, names it, and leaves everything as it was;
5. the current database and its `-wal` / `-shm` are moved, untouched,
   into a `pre-restore-YYYYMMDD-HHMMSSZ` folder beside it — nothing ever
   deletes that folder; remove it yourself once you are sure;
6. the copy takes the database's place, and the app opens it and runs the
   integrity check.

While it runs, the window shows **Restoring…**, the commands are off, and Quit
is refused until it ends. A failure is shown in a panel. A backup made by an older
version of the apps is migrated when it is opened, after a backup of its
own.

If the current database is damaged, its backup in step 2 may fail; the
restore goes on, and the `pre-restore-…` folder still holds the file.

## The Vault database

The passwords [Vault](../../vault) keeps are in a KeePass file of their
own, `.kdbx`, encrypted with your master password. It stays separate from
the shared database; the app looks after it beside it, from the outside:
it never decrypts it and never asks for the password.

**Choosing it.** In **Settings ▸ Vault**, **Choose Database…**
opens in the folder of the file chosen now, or with none in that of the file
Vault opened last. Pick the file you already use, wherever it is; it is not
moved or changed. A file that is not a KeePass file is refused. Vault can choose
it for you: when you save a database to a new file there, it asks whether this
app should monitor it, and a yes does the same as choosing it here. **Stop
Managing** forgets it; the file and its backups stay. If it is in iCloud Drive,
macOS may ask whether the app may read files there, and a file iCloud has
evicted is downloaded when it is checked.

**The check** runs at launch, daily, on Check Databases Now, and when a backup fails.
Without the password it can tell whether the file is complete:

| Format | What is checked |
|---|---|
| KDBX 4 | every header field, the header's own checksum, and the chain of encrypted blocks up to the end mark, which must be the end of the file. A file cut short, half written or half synced is found, as is any change to the header |
| KDBX 3, KeePass 1 | the header's fields, and that the encrypted part is whole cipher blocks |

A changed byte *inside* the encrypted data is out of its reach: those
checksums are keyed with the password. Vault has the key, so it does that
part. Each time it unlocks a KDBX 4 file, and after each save, for which it
reads the file back from disk and opens it again, it records the file's
SHA-256 and what it found. The app compares fingerprints, within a few
seconds of Vault recording something:

| Health says | It means |
|---|---|
| *Contents verified — today @ 13:24* | the file is, byte for byte, what Vault opened then and found sound |
| *Structure intact — changed since verified* | the file is complete, but not what Vault last verified: another device or app saved it, or it was damaged. Unlock it in Vault to find out |
| *Structure intact — checked …* | the file is complete; Vault has never verified it (always so for KDBX 3 and KeePass 1, whose format proves too little) |
| *Problems found — …* | the file is incomplete, or Vault found its contents damaged |

Only fingerprints, times and results are recorded (in the shared
database, see [Where things are](#where-things-are)), never a password or key. The record
is not signed: it guards against accidents, not against a program running
as you that sets out to forge it. A key file, if you use one, is not looked
after: keep a copy of it yourself, since the database cannot be opened
without it.

**Backups** follow the shared database's rules ([Backups](#backups)) with
these differences:

- they are byte-for-byte copies, still encrypted, named after the file:
  `Master-YYYYMMDD-HHMMSSZ.kdbx`;
- they are made when the shared database's are, in the same folder, with the
  same number kept;
- beside them is a copy under the file's own name, `Master.kdbx`, always the
  current version: see [A copy for your phone](#a-copy-for-your-phone);
- a scheduled pass makes a copy only when the file has changed since the
  newest one, so the ones kept are different versions.
  The line reads *Last backup …; unchanged as of …*. Back Up Now always
  copies;
- a damaged file is never copied, so it cannot push a good backup out;
- the newest backup whose contents Vault verified is never removed, even
  beyond the number kept.

Retention goes by the file's name: after switching to a different file
with the same name, the older file's backups count, and are removed, as
its own.

### A copy for your phone

With the backup folder in iCloud Drive, a KeePass app on a phone can open
`Master.kdbx` there and keep opening the same file. It is brought up to date
within a minute or so of a change to the Vault database, never from a
damaged file, and only while automatic backups are on.

**Use it for reading only.** Nothing done to it comes back to the Vault
database. If it was changed there, it is renamed `changed-Master-….kdbx`
before the current version is put in its place, so the change is not lost:
open that file in Vault to get it out. Nothing deletes it.

**Connections.** Vault reads the file, closes it, and keeps the unlocked
copy in memory, so it does not show as having the file open. The list under
Vault therefore includes the KeePass apps that are running (Vault, MacPass,
KeePassXC, Strongbox), which *may* have it unlocked.

**Restoring.** Quit Vault first: the restore is refused while a KeePass
app is running, since it would save its own copy over the restored one.
Then **Restore from Backup…** and choose a backup; the question that follows says
whether Vault verified its contents. It must be complete, and not one Vault
found damaged; the current file,
damaged or not, is copied into the backup folder as `pre-restore-…`, which
nothing ever deletes; and the backup takes the file's place in one step. If
the file changed meanwhile (a sync, say) it is left alone. The restored
file opens with the master password it had at the time.

Restoring the *shared* database does not change which Vault database is
looked after, or the backup settings.

## Where things are

| What | Where |
|---|---|
| The shared database (default) | `~/Library/Application Support/Hermit OS/shared_data.db` |
| Its journal and shared memory | `shared_data.db-wal`, `shared_data.db-shm` beside it |
| Backups (default) | `~/Library/Application Support/Hermit OS/backups/` |
| The Vault database | wherever you keep it; its path is `vault_path` in the shared database's `shared_settings`, what its backup passes recorded the `vault_backup_…` keys |
| Its backups | in the same folder as the shared database's |
| What Vault proved | `vault_proofs` in the shared database's `shared_settings`, written by Vault only: one line per fingerprint, the last 1000 |
| The apps' own files | `notes/`, `tasks/` and `browser/` in `~/Library/Application Support/Hermit OS/` |
| Locks and sockets, needing no backup | `run/` in the same folder; the one-copy lock is `run/hermit_db.lock` |
| A database kept elsewhere | the path in `~/Library/Application Support/Hermit OS/location` (one line), if that file exists |
| The app | `~/Applications/hermit_db.app` |

The location rule is the shared module's: `$HERMIT_SHARED_DB` when set
(an absolute path), else the `location` pointer file, else the default.
Hermit OS Database Manager, Notes and Tasks all follow it, so they always open the
same file. The database must be on a local disk, outside iCloud Drive,
Dropbox and other synced folders; the module refuses such a file, and
the app then quits with the reason.

There is no settings file of the app's own: the backup policy is in the
database, the login item is macOS's.

## Starting at login

The daemon makes backups and runs checks only while it is running, so
**Settings > General** registers it as a login item through
`SMAppService`. macOS ties the registration to the bundle that made it:
register from the installed copy in `~/Applications`, not from a `make
run` in the source tree. The first registration may need your approval
under System Settings ▸ General ▸ Login Items; the checkbox shows the
real state after the attempt. Turning it off there, or in Settings,
unregisters it.

## Running from the source tree

`make run` runs the daemon on a sandbox database at
`dev/data/shared_data.db` (created on the first run, as the app would
create the real one), never the per-user file: the Makefile sets
`HERMIT_SHARED_DB` for every run and test. Backups of the sandbox go to
`dev/data/backups/`. Quit it from the lantern's menu or with Ctrl-C.
