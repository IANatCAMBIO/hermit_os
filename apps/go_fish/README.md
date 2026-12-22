# go_fish

A fast, lightweight macOS window switcher with a thumbnail grid. Replaces
Cmd+Tab — which switches between *apps* — with a per-window switcher that
lets you jump directly to a specific window, even across many windows of
the same app.

## Features

- **Cmd+Tab** opens a thumbnail grid of every window across every app
- **Cmd+\`** scopes the grid to the current app's windows
- **MRU sorted** — a quick tap-and-release Cmd+Tab toggles between your
  two most recent windows
- **Keyboard + mouse** — Tab / Shift+Tab to cycle, hover to select,
  click to commit
- **Per-tile metadata** — window title across the top of the thumbnail, app icon
  and name below, and an **X** button to close the window without leaving the grid
- **Parent window marked** — in an app with several windows, a **★** before
  the title marks its main window: the one its Window menu's Cmd+0 item
  names. Apps without that item (Terminal) get no star
- **Focus on one app** — **⧉** cascades and **⊞** tiles an app's windows,
  minimizing every other app's
- **Includes minimized windows** (shown with the app icon); selecting one
  restores it
- **Resilient to unresponsive apps** — apps that don't respond within
  100 ms still appear in the grid as a placeholder with a "not responding"
  badge, so a hung app can't stall the switcher
- **Space-aware** — activating a window on another Space switches Spaces
  automatically
- **Menu-bar entry** with Show Window Grid, Minimize All, Cascade All,
  About, Settings, and Quit
- **Opt-in auto-launch** — toggle **Start at boot** in the menu to add
  go_fish to your Login Items (System Settings > General > Login Items),
  with a built-in 3-attempt backoff so a missing permission can never
  turn into a per-login prompt loop
- **Works under Secure Event Input** — when an app holds Secure Event
  Input (Terminal during `sudo`, password managers, some VPN clients),
  keystrokes are invisible to *any* third-party event tap. go_fish
  registers its shortcuts as system hotkeys instead, which still fire, so
  Cmd+Tab keeps opening the grid.
- **Thumbnail caching** so the grid opens instantly for recently-focused
  windows
- **Auto-sized panel** that adapts to the number of open windows
  and to the size of the display it opens on
- **Parallel window enumeration** — the per-app AX queries run
  concurrently via GCD, so total grid-open latency is `max(per-app
  latency)` rather than the sum across every running app
- **Always-on background app** ~0% idle CPU, ~60–80 MB resident
- **Scoped to one Space** With multiple Spaces in MacOS, go_fish will only show apps on your current space

## Quickstart

```sh
# go_fish compiles in lib/shared_ui from the Hermit OS repository, so build
# it from a clone of the whole repository:
git clone https://github.com/IANatCAMBIO/hermit_os.git
cd hermit_os/apps/go_fish

# Build go_fish.app from ./src into this folder. No sudo.
# Requires Xcode Command Line Tools (clang).
make

# Launch it (it's a menu-bar app; no auto-launch by default):
make run          # or: open go_fish.app
```

`make` compiles the Objective-C sources, generates the app icon from
`resources/app_icon.png`, assembles `./go_fish.app`, and signs it. `make install`
quits any running go_fish, replaces `~/Applications/go_fish.app` with the
fresh build, and leaves it ready to launch. The bundle is self-contained, so
you can also just move it wherever you like.

Run `make cert` once to create a stable local signing certificate, so the
Accessibility grant survives rebuilds instead of being reset by each new
ad-hoc signature.

`make test` runs the switcher state-machine tests. They link the real
`src/switcher.m` against stub backend functions, so they need no
permissions, no window server, and no built app.

The first launch will prompt for two permissions in **System Settings →
Privacy & Security**:

1. **Accessibility** → enable `go_fish`
2. **Screen Recording** → enable `go_fish`

Then re-launch. There are no system shortcuts to turn off: while go_fish
runs it switches off the system Cmd+Tab and Cmd+\` itself, and puts your
settings back when it quits.

Press Cmd+Tab. The grid pops up. Cycle with Tab, release Cmd to commit,
Esc to cancel. If you want go_fish back automatically next login, click
the menu-bar hook and check **Start at boot**.

## Repo layout

```
go_fish/
├── README.md
├── Makefile               # compiles ./src → ./go_fish.app; also `cert`, `run`, `test`
├── go_fish.app            # the built bundle (produced by make)
├── docs/                  # USER_GUIDE.md, BUILD.md
├── src/                   # Objective-C source
├── resources/             # Info.plist, app_icon.png (icon and menu-bar hook), maui.png
└── tests/unit/            # switcher state-machine tests (make test)
```

## Documentation

- [USER_GUIDE.md](docs/USER_GUIDE.md) — full keyboard/mouse reference, menu
  items, auto-launch / "Start at boot", system shortcuts,
  configuration, troubleshooting
- [BUILD.md](docs/BUILD.md) — build requirements, code
  signing, cross-compilation

## How it works

Written in Objective-C against AppKit, Accessibility, and CoreGraphics:

- **Hotkey capture** — Cmd+Tab, Cmd+Shift+Tab, Cmd+\` and Cmd+Shift+\`
  are Carbon `RegisterEventHotKey` hotkeys. The WindowServer matches them
  itself, so unlike an event tap they keep working under Secure Event
  Input. While a hotkey-started activation is open, go_fish polls the
  modifier state every 10 ms for the release that commits it, and while
  the grid is up it registers Escape and Cmd+Escape to cancel. With the
  Cmd modifier, the system Cmd+Tab, Cmd+Shift+Tab and Cmd+\` (which would
  otherwise win) are switched off via the private
  `CGSSetSymbolicHotKeyEnabled` while go_fish runs; on quit go_fish puts
  back whatever is saved in System Settings.
- **Window enumeration** — `kAXWindowsAttribute` per running app,
  snapshotted on demand (no background polling) and parallelized across
  apps via `dispatch_apply` so latency scales with the slowest app, not
  the sum of all apps. A 100 ms per-app
  `AXUIElementSetMessagingTimeout` guards against unresponsive processes
  stalling the snapshot; the offending app appears as a placeholder
  instead.
- **MRU tracking** — fed by
  `NSWorkspaceDidActivateApplicationNotification` plus per-app
  `AXObserver` callbacks on focused-window changes
- **Thumbnails** — `CGWindowListCreateImage` resolved via `dlsym` (the
  symbol was obsoleted in the macOS 15 SDK headers but still ships in
  CoreGraphics at runtime), downscaled to 600 px and LRU-cached by
  `CGWindowID`
- **Activation** — `kAXMinimizedAttribute = false` + `kAXRaiseAction` +
  `NSRunningApplication.activateWithOptions:`; macOS handles the Space
  switch as a side-effect
- **Optional auto-launch** — the **Start at boot** menu item adds the
  enclosing `go_fish.app` bundle to the per-user Login Items list via the
  `LSSharedFileList` session list. Registering the *bundle* (not the bare
  binary) is what lets it launch with no Terminal window: LaunchServices
  runs a `.app` directly, whereas a loose Unix binary in Login Items is
  hosted by Terminal.app. The binary tracks permission-failure attempts
  in `~/Library/Application Support/Hermit OS/go_fish/attempts.txt`, giving up
  cleanly (`exit 0`) after the 3rd failed preflight so a missing grant
  can't re-prompt on every login.

## License

BSD 3-Clause, with the rest of Hermit OS ([LICENSE](../../LICENSE)).
