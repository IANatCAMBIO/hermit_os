# Shepherd

![Shepherd's window, listing four running Claude Code instances](docs/images/screenshot.png)

Shepherd looks after [Claude Code](https://claude.com/claude-code) on your
Mac. It shows every instance running now, whether it is busy, idle or waiting
for you, and what it is doing; lists every past session, ready to reopen in
Terminal; counts the tokens and time each day takes; and lets you edit the files that instruct Claude and back up its
whole configuration.

## Quickstart

**Prerequisites**

- macOS 14.0 (Sonoma) or later
- Xcode Command Line Tools: `xcode-select --install`
- Claude Code, installed so that `claude` runs in a Terminal window

**Clone and build.** Shepherd needs no libraries:

```sh
git clone https://github.com/IANatCAMBIO/hermit_os.git
cd hermit_os/apps/shepherd
make install
```

`make install` builds the bundle and copies it to
`~/Applications/Shepherd.app` (per-user; no `sudo`). A running copy is quit
first and reopened afterwards.

| Command | What it does |
|---|---|
| `make` | build `Shepherd.app` in this folder |
| `make run` | build, then launch |
| `make install` | build, then install to `~/Applications` (`INSTALL_DIR=/Applications` for every user) |
| `make test` | release checks: a warning-free build, then the unit, feature and interface tests |
| `make clean` | remove the build products and the bundle |

See [BUILD.md](docs/BUILD.md) for the toolchain and test targets.

## First run

Launch from `~/Applications`, or `make run`. There is nothing to set up:
Shepherd reads what Claude Code keeps in `~/.claude`. It changes no system
settings and sends nothing anywhere.

**Automation.** The first time you show a running instance, macOS asks
whether Shepherd may control Terminal. It needs that to find the right tab.
Opening past sessions works without it.

**Files and folders.** If you use Claude Code in projects in Desktop,
Documents or Downloads, macOS asks before Shepherd reads the context files
there.

**Code signing.** The build signs with your first "Apple Development"
certificate if you have one, so these permissions survive rebuilds. Without
one it uses an ad-hoc signature, and macOS may ask again after each install.

## Uninstalling

1. Quit Shepherd and delete it:

   ```sh
   rm -rf ~/Applications/Shepherd.app
   defaults delete io.camb.hermit.shepherd
   ```

2. Your backups stay in `~/Library/Application Support/Hermit OS/shepherd/backups`,
   or the folder you chose in Settings, and the tokens used and
   time worked each day in `usage.json` beside it. Delete them if you no longer want them.

Claude Code and its sessions are not affected.

## Features

- **See every instance at once**: busy, idle or waiting for you, what each is
  doing this second, and how many tokens it holds and has used.
- **A glance at the menu bar**: whether a session is working (🟢), waiting for
  you (⚠️) or neither (🔴), and the tokens used today or the app's icon. The
  window minimizes there too.
- **What you use each day**: a graph of the tokens of the past 7 or 28 days, how
  long you worked, and a history that outlasts the sessions Claude Code deletes.
- **Reopen any session**: double-click it, and Terminal opens in its folder
  with the session restored.
- **Jump to a running instance**: double-click it to bring its Terminal tab
  to the front.
- **Every context file in one list**: instructions, memory, skills, agents,
  commands, plans and settings, from all your projects, with an editor.
- **Back up and restore Claude Code**: one archive of its configuration,
  sessions included, restored as a merge or as a clean copy.
- **Clean up** the caches and leftovers that Claude Code can make again.

Every feature in full: [USER_GUIDE.md](docs/USER_GUIDE.md).

## License

BSD 3-Clause, with the rest of Hermit OS ([LICENSE](../../LICENSE)).
