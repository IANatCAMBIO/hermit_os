# AppCleaner

AppCleaner uninstalls Mac apps properly. Dragging an app to the Trash leaves
its caches, preferences, containers and launch agents behind; AppCleaner
finds them and moves them to the Trash with it. It also works from the other
end, finding what apps you deleted long ago left on the disk. There is a
window for everyday use and an `appcleaner` command for the terminal.

## Quickstart

**Prerequisites**

- macOS 14.0 (Sonoma) or later
- Xcode Command Line Tools: `xcode-select --install`
- Optional: [Claude Code](https://claude.com/claude-code), installed and
  signed in, to review the orphan scan's findings

**Clone and build.** AppCleaner needs no libraries:

```sh
git clone https://github.com/IANatCAMBIO/hermit_os.git
cd hermit_os/apps/appcleaner
make install
```

`make install` builds the bundle and copies it to
`~/Applications/AppCleaner.app` (per-user; no `sudo`). A running copy is
quit first and reopened afterwards.

| Command | What it does |
|---|---|
| `make` | build `AppCleaner.app` in this folder and the `appcleaner` command in `build/` |
| `make run` | build, then launch |
| `make install` | build, then install the app to `~/Applications` (`INSTALL_DIR=/Applications` for every user) |
| `sudo make install-cli` | install the `appcleaner` command to `/usr/local/bin` |
| `make test` | release checks: a warning-free build, then the unit, feature and interface tests |
| `make clean` | remove the build products and the bundle |

See [BUILD.md](docs/BUILD.md) for the toolchain, dependencies and test targets.

## First run

Launch from `~/Applications`, or `make run`. The window lists your apps; the
trash button on a row shows everything that would go, and nothing moves until
you press Move to Trash. AppCleaner changes no system settings.

**App Management.** macOS may stop AppCleaner from moving other apps. If a
move fails, the message has a button that opens System Settings ▸ Privacy &
Security ▸ App Management, where you turn AppCleaner on. Items owned by root
bring up macOS's administrator-password prompt instead.

**Code signing.** The build signs with your first "Apple Development"
certificate if you have one, so that permission survives rebuilds. Without
one it uses an ad-hoc signature, which macOS ties to a single build: the
permission has to be given again after each install.

**Claude Code.** Scan for Orphan Files sends the paths it finds, never the
files' contents, to Claude for review. Turn that off in Settings ▸ Orphans;
without Claude Code the scan still works, unreviewed.

## Uninstalling

1. Quit AppCleaner and delete it:

   ```sh
   rm -rf ~/Applications/AppCleaner.app
   ```

2. Delete its settings and log:

   ```sh
   defaults delete io.camb.hermit.appcleaner
   rm -rf ~/Library/Logs/AppCleaner
   ```

3. If you installed the command:

   ```sh
   sudo rm -f /usr/local/bin/appcleaner
   ```

4. Turn off its entry in System Settings ▸ Privacy & Security ▸ App
   Management, if you added one.

Files it moved to the Trash stay there until you empty it.

## Features

- **Takes the leftovers too**: every matched file is listed with its size and
  full path, and you untick what you want to keep.
- **Finds orphan files** that no installed app owns, grouped by the app they
  came from. Nothing is ticked for you.
- **A second opinion from Claude Code** on each orphan group: which app it
  came from, and whether it is really abandoned. Groups still in use are
  dropped from the results.
- **Goes to the Trash**, so a mistake made in the app can be put back. An app
  that is open is quit first, if you agree, and its launch agents are unloaded.
- **Leaves a stub .app** if you ask, so management software that reinstalls
  missing apps finds the app still there.
- **Three levels of matching**, from exact names to company and team ID.
- **Drop or pick**: a small window to drop apps on, or a list of your apps
  with multiple selection.
- **A command-line tool** that also measures disk usage, caches and logs, and
  deletes nothing without `--execute`. Its deletions are permanent.

Every feature in full: [USER_GUIDE.md](docs/USER_GUIDE.md).

## License

BSD 3-Clause, with the rest of Hermit OS ([LICENSE](../../LICENSE)).
