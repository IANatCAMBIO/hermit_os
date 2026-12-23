# go_fish

go_fish replaces Cmd+Tab on macOS, which switches between *apps*, with a
switcher for *windows*: a grid of thumbnails that takes you straight to one
window, even among many of the same app. It also cascades, tiles and
minimizes them.

## Quickstart

**Prerequisites**

- macOS 14 (Sonoma) or later
- Xcode Command Line Tools: `xcode-select --install`

**Clone and build.** The app compiles in the shared interface module from
`lib/` in the Hermit OS repository:

```sh
git clone https://github.com/IANatCAMBIO/hermit_os.git
cd hermit_os/apps/go_fish
make install
```

`make install` builds the bundle and copies it to `~/Applications/go_fish.app`
(per user; no `sudo`). Re-running it replaces the previous copy.

| Command | What it does |
|---|---|
| `make` | build `go_fish.app` in this folder |
| `make run` | build, then launch |
| `make install` | build, then install to `~/Applications` |
| `make test` | release checks: a warning-free build and the tests of the switcher |
| `make cert` | once: make a signing certificate, so the permissions survive rebuilds |
| `make clean` | remove `build/` and the bundle |

See [BUILD.md](docs/BUILD.md) for the toolchain and the test targets.

## First run

Open **go_fish** from `~/Applications`. It lives in the menu bar, as a
fishing hook. On the first launch it asks for two permissions in **System
Settings ▸ Privacy & Security**, and quits until it has them:

1. **Accessibility** — to list, raise and restore the windows of other apps.
2. **Screen Recording** — for the thumbnails. Without it the grid shows app
   icons.

Allow both, then open go_fish again and press Cmd+Tab.

**Code signing.** macOS ties both permissions to the app's signature. Run
`make cert` once, or have an "Apple Development" certificate, and they
survive a rebuild; with the ad-hoc signature used otherwise they are asked
for again after each install.

**What it changes.** While it runs, go_fish switches off the system's own
Cmd+Tab and Cmd+\`, and puts your settings back when it quits. **Start at
boot**, in its Settings, adds it to your Login Items; it is off until you
turn it on.

## Uninstalling

1. Turn off **Start at boot** in go_fish's Settings.
2. Quit go_fish from its menu. The system's Cmd+Tab works again at once.
3. Delete `~/Applications/go_fish.app`, and turn go_fish off under
   Accessibility and Screen Recording in System Settings.
4. To remove its settings too:

   ```sh
   defaults delete io.camb.hermit.go_fish
   rm -rf ~/Library/Application\ Support/Hermit\ OS/go_fish
   ```

## Features

Compared with the system's Cmd+Tab:

- **Every window, not every app** — a grid of live thumbnails, minimized
  windows included; **Cmd+\`** shows only the current app's
- **Most recent first** — a quick tap of Cmd+Tab goes back and forth between
  your last two windows
- **Keyboard or mouse** — Tab and Shift+Tab, or hover and click; an **X** on
  each tile closes that window
- **Arranges windows** — **⧉** cascades and **⊞** tiles one app's windows
  and minimizes the rest; the menu cascades or minimizes everything
- **Marks the main window** — a **★** where an app has several windows
- **Never waits for a hung app** — one that does not answer in 100 ms is
  shown as "not responding"
- **Works while a password is being typed** — its shortcuts keep working
  under Secure Event Input, where other switchers go deaf
- **Light** — about 0% CPU when idle and 60–80 MB of memory

It shows the windows of the current Space. Everything in detail is in
[USER_GUIDE.md](docs/USER_GUIDE.md).

## License

BSD 3-Clause, with the rest of Hermit OS ([LICENSE](../../LICENSE)).
