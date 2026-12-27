# Using go_fish

go_fish replaces the default macOS Cmd+Tab application switcher with a grid
of window thumbnails — every window of every regular app, including
minimized ones, each addressable individually.

## First run

Open **go_fish** from `~/Applications`, where `make install` put it. It runs
as a menu-bar app that you start yourself; starting at login is the **Start
at boot** setting.

On the first launch, go_fish needs two permissions and will exit with a
message after each. Grant them in **System Settings → Privacy & Security**:

1. **Accessibility** — required to read each app's window list, raise
   windows, and un-minimize them.
2. **Screen Recording** — required to capture live thumbnails of windows.

If you launch before granting permissions, the binary will exit and
write the failure to its attempt counter at
`~/Library/Application Support/Hermit OS/go_fish/attempts.txt`. The next two
launches add a 1 s and 2 s sleep before retrying; after a 3rd failed
preflight, the next launch exits *cleanly* (`exit 0`) without asking and
resets the counter — so when launched as a Login Item, a missing permission
re-prompts at most three times across logins instead of on every single one.
A successful start also resets the counter.

After granting both, re-launch. You should see:

```
go_fish running. Press Cmd+Tab to switch windows, or click the hook in the menu bar.
```

A fishing-hook icon appears in the right side of the menu bar while
go_fish is running. Click it to drop down a menu:

- **Show Window Grid** — opens the all-apps grid (same as Cmd+Tab).
- **Minimize All** — minimizes every standard window of every regular
  app. Windows already minimized are skipped.
- **Cascade All** — un-minimizes minimized windows, resizes each to
  ~75% of the visible screen area (clamped to 480×320 / 1600×1000), and
  arranges them in a staircase on the screen under the cursor. The
  cascade runs back-to-front, so the bottom-most window lands at the
  top-left and every window's title bar stays visible. Apps that refuse
  AX position writes (fixed-UI Electron tools, full-screen apps that
  don't expose `AXFullScreen`, etc.) are skipped; go_fish's error output
  (see [Troubleshooting](#troubleshooting)) names them.
- **About…** — the About panel every Hermit OS app has: the version, when it
  was built, and links to Hermit OS and the BSD license.
- **Settings…** — see [Configuration](#configuration).
- **Quit** — terminates go_fish. The keyboard shortcut listed beside it
  (⌘Q) only works while the menu is open; there's no key window
  otherwise.

## The system's own Cmd+Tab and Cmd+\`

macOS's Cmd+Tab, Cmd+Shift+Tab (the Dock's app switcher) and Cmd+\` ("Move
focus to next window") would win over go_fish's hotkeys. With the Cmd
hotkey modifier, go_fish switches all three off while it runs, so there is
nothing to change in System Settings. When go_fish quits it puts back
whatever System Settings has saved for each one, so a shortcut you turned
off there stays off.

If go_fish crashes or is killed with `kill -9`, the three stay off until
go_fish runs and quits again (or you log out).

## Using the switcher

| Action                          | Result                                             |
| ------------------------------- | -------------------------------------------------- |
| **Cmd + Tab**                   | Open the grid with every app's windows; pre-select the next-most-recent |
| **Cmd + \`**                    | Open the grid filtered to the **current app**'s windows only |
| **Click the menu-bar hook → "Show Window Grid"** | Open the grid (all apps; no Cmd needed; commit by clicking a tile) |
| **Tab** (while Cmd held)        | Cycle forward                                      |
| **Shift + Tab** (while grid is open) | Cycle backward                                |
| **Move mouse over a tile**      | Hover-select: the selection follows the cursor     |
| **Click a tile**                | Select that tile and commit immediately            |
| **Click the X on a tile**       | Close that window (AX-press its close button); the tile drops out of the grid without dismissing the panel |
| **Click ⧉ on a tile**           | Minimize every other app's windows and cascade this app's windows |
| **Click ⊞ on a tile**           | Minimize every other app's windows and tile this app's windows to fill the screen under the cursor |
| **Click Recent or By App** (bottom right of the grid) | Order the tiles by last use, or by app name and then title; the choice is remembered |
| **Release Cmd**                 | Commit: focus the selected window                  |
| **Escape**                      | Cancel: close the grid, do nothing                 |

Cmd+\` always shows the grid, even if the current app has just one
window — useful for confirming what's open without context-switching.

Keyboard and mouse can be mixed freely: hover changes the selection that
Cmd-release would commit to, and a click bypasses the Cmd-release step
entirely (so you don't even need to be holding Cmd anymore once the grid
is up).

⧉ and ⊞ bring back the app's minimized windows but leave its windows on
other Spaces where they are. Tiled windows fill the screen edge to edge,
most recently used first: from the top left, rightwards, then down a
row. An app that sizes its windows in whole steps, as Terminal does in
rows and columns of text, gets rows of slightly different heights: the
lower rows take a whole number of steps and the top row the largest that
fits in the rest, which can leave a narrow gap beside or below a window.
An app that won't shrink a window to its share of the screen leaves that
window overlapping its neighbours.

When you commit:

- If the chosen window is **minimized**, go_fish un-minimizes it (restoring
  it to its last size and position) and brings it to the front.
- If the chosen window is **already frontmost**, nothing visible happens —
  same as native Cmd+Tab.

## What appears in the grid

Every "standard" window of every running app whose activation policy is
*regular* (i.e. apps that show up in the Dock). This includes:

- Visible windows on the current Space, of every display
- Windows of hidden apps (Cmd+H)
- Minimized windows, from any Space (shown with their app icon and a small "minimized"
  badge, since no live image is available)
- One placeholder per **unresponsive app** — apps that don't reply to
  the AX windows query within 100 ms. The placeholder uses the app icon,
  shows a red "not responding" badge, dims the tile to 70%, and omits
  the X button (we can't reliably close a specific window through an
  app that isn't talking back). Clicking the tile still activates the
  app via `NSRunningApplication`, which usually unsticks it.
- With **Show apps without windows** ticked in Settings, one tile per
  running app that has no windows. Choosing it reopens the app, as a click
  on its Dock icon would; its X quits the app.

It excludes windows on other Spaces, palettes, system dialogs, menu-bar–only apps, the Dock, etc.

### Tile anatomy

Each tile shows, top to bottom:

- The **X close button** at the left, then the **⊞ tile** and **⧉ cascade**
  buttons, in a row of their own. Tile and cascade can each be turned off
  in Settings. The symbol under the pointer lights up: red for close, blue
  for tile, green for cascade.
- The **window title** (or the app name as a fallback when the window
  has no title), centered across the full width of the thumbnail.
  A title that is too long keeps its beginning and end, with the middle
  shortened to "…". When an app has two or more windows, its **parent
  window** is marked with a **★** before the title. An app with a parent
  window puts a "show the main window" command on **Cmd+0** in its Window
  menu (Mail's Message Viewer, Calendar, Messages, Notes' Library); Cmd+0
  elsewhere (Actual Size, Default Font Size) is ignored. go_fish stars the
  window that names that command: its title is the name, or has it as one
  part of a title split by a dash ("Notes - Library"), or its internal
  window identifier carries it. If several windows qualify, the oldest one
  gets the star. Mail is the exception: its Cmd+0 names every message
  viewer, so in Mail the star always goes on the window whose title starts
  with "Inbox", even when it is Mail's only window. Apps without that command, such as Terminal, whose windows are
  all equals, get no star. The menu is read in the background the first
  time go_fish sees an app with several windows, so the star appears from
  the next grid on.
- The **thumbnail** (live capture for visible windows; app icon for
  minimized or just-snapshotted ones). A "minimized" or "not responding"
  badge overlays the bottom-left when applicable.
- The **app icon** (16×16) and, to its right, the **app name** in bold, centered
  together. An override's icon and name replace them.

The selected tile is wrapped in a translucent accent-colored highlight
that follows the keyboard or mouse selection.

Unless **By App** is chosen, windows are ordered **most-recently-used
first**, so:

- Position 1 (the one pre-selected when the grid opens) is always the window
  you were on just before the current one. A quick Cmd+Tab — press and
  release without cycling — toggles between the last two windows you used.
- Repeated quick Cmd+Tabs ping-pong between those two, the same way native
  Cmd+Tab does for apps.
- Windows you've focused at any point during this go_fish session are
  ordered by recency; the others on screen follow in z-order.
- After those come minimized windows, then windows of hidden apps that
  haven't been focused, apps without windows, and apps that are not
  responding. With **Show minimized windows last in the grid** off, a
  minimized window keeps its place by recency.

**By App** also puts minimized windows (with that setting on), apps without
windows and apps that are not responding at the end, in that order.

MRU is rebuilt in memory each time go_fish starts (seeded from the current
z-order) and updated by listening to `NSWorkspaceDidActivateApplication`
notifications plus per-app `kAXFocusedWindowChangedNotification`
observers, so within-app window switches (clicking another window,
in-app Cmd+\`, etc.) also register.

## Configuration

**Settings…** shows a row of three sections at the top of its window, as
every Hermit OS app's Settings does: **General** (Start at boot),
**Behavior** and **Overrides**. Behavior has:

| Setting                                  | Default |
| ---------------------------------------- | ------- |
| Show apps without windows                | off     |
| Show minimized windows last in the grid  | on      |
| Show cascade button in grid              | on      |
| Show tile button in grid                 | on      |
| Hotkey: Cmd+Tab or Ctrl+Tab              | Cmd+Tab |
| Quick switch delay: 75, 100 or 150 ms    | 100 ms  |

**Enable window title overrides**, off by default, gives windows another
name and icon in the grid. Each row of the table matches a window's title,
as a **Substring** or **Exact**. Double-click a text to edit it, or the icon
to choose an `icns`, `ico` or `png` file. Drag the window taller for more of
the table.

Other configuration points live in the source:

| Setting               | Where to change in source                          | Default                  |
| --------------------- | -------------------------------------------------- | ------------------------ |
| Trigger keys          | `hotkeys.m` → `gf_switch_hotkeys`                  | Tab, \`                  |
| Tile size             | `panel_view.m` → `gf_full_tile_width`                | 1/6 of screen width or 1/3.75 of its height, whichever is smaller; at least 240pt |
| Panel clamp           | `panel_view.m` → `gf_grid_layout` `avail_w`/`avail_h` | 90% × 85% of screen      |
| Per-app AX timeout    | `windows.h` → `ax_app_timeout`                      | 0.1 s                    |
| Thumbnail cache cap   | `thumbs.m` → `thumb_cap`                           | 30 entries               |
| Thumbnail stale-after | `thumbs.m` → `thumb_stale_after`                    | 30 s                     |
| Cascade offset        | `arrange.m` → `gf_cascade_geometry` `offset`        | 32pt                     |
| Cascade target size   | `arrange.m` → `gf_cascade_geometry`                 | 75% of vf, clamped       |

To rebuild after editing, see [BUILD.md](BUILD.md).

## Running in the background, always

go_fish runs as an accessory app (no Dock icon by default; only the
menu-bar hook) and idles at effectively zero CPU until you press the
hotkey.

### Auto-launch on login: Start at boot

Open Settings from the menu-bar hook and tick **Start at boot**, under
**General**. That adds the
`go_fish.app` bundle to your per-user **Login Items** (the list under
**System Settings → General → Login Items**, the same one the "+" button
populates), via the `LSSharedFileList` session list. Contract:

- **No effect on the currently running instance.** The entry takes effect
  on your next login; the current process keeps running.
- **No Terminal window at login.** The login item points at the `.app`
  bundle, which LaunchServices runs directly. (A bare Unix binary in
  Login Items has no opener, so macOS hosts it in Terminal — the stray
  window older builds showed. If you enabled Start at boot under one of
  those builds, re-toggle it once after upgrading so the entry repoints
  at the bundle.)
- **Matched by resolved path.** The toggle reflects whether *this*
  install is registered. A stale entry pointing at a different location
  (e.g. an old dev-build path) reads as not installed, so the checkmark
  tracks the app you're actually running.
- **Unchecking** removes that entry from the list.
- **Launches once at login.** Unlike the old LaunchAgent, a Login Item is
  not auto-restarted if it crashes. A permission-prompt guard still
  applies: the binary tracks attempts in
  `~/Library/Application Support/Hermit OS/go_fish/attempts.txt`, sleeping 0 s, 1 s,
  then 2 s before consecutive permission preflights. The launch after the
  3rd failure exits with `0` without asking and resets the counter — so a
  missing permission can't re-prompt on every login.

You can inspect or edit the same list from the command line:

```sh
# list current login items
osascript -e 'tell application "System Events" to get the name of every login item'

# remove go_fish's entry by hand
osascript -e 'tell application "System Events" to delete (every login item whose name is "go_fish")'
```

> Earlier versions registered a LaunchAgent at
> `~/Library/LaunchAgents/com.local.gofish.plist` instead. If you ran one
> of those, remove that legacy plist by hand:
> `rm ~/Library/LaunchAgents/com.local.gofish.plist`.

## Resource footprint

- Idle: a few tens of MB resident, ~0% CPU. The only ongoing background
  work is registered hotkeys waiting on the run loop, plus
  occasional thumbnail re-captures triggered by focus/activation events
  (a single `CGWindowListCreateImage` per event, ~10–30 ms each).
- Per activation: one round of AX enumeration plus, if the cache is hit,
  zero capture work — thumbnails appear instantly.
- A thumbnail cache holds up to 30 recently-focused windows (LRU,
  ~25–30 MB at the cap on a laptop display, up to ~45 MB on a 5K one). It's pre-warmed at startup (visible windows are
  captured serially over a few seconds at utility priority) and refreshed
  whenever a window gets focused, an app gets activated, or you activate
  a window via go_fish itself. Cached entries older than 30 s get
  re-captured in the background when the grid opens — the stale version
  is still displayed instantly while the refresh runs. The cache is emptied
  once the grid has been closed for 45 s; tiles then show the app icon until
  their capture is in.
- Window list is **not** maintained in memory between activations; it's
  snapshotted on demand.

## Troubleshooting

### Cmd+Tab still opens the system switcher

go_fish is not running, the hotkey is set to Ctrl+Tab in Settings, or one of
the Cmd hotkeys failed to register: go_fish then leaves the system's
shortcuts on. For the last, look for `could not register hotkey` as described
[below](#cmdtab-silently-does-nothing-system-switcher-also-doesnt-appear).

### Panel doesn't appear, but the system one is disabled

- Confirm Accessibility permission is granted (System Settings → Privacy
  & Security → Accessibility). The toggle must be **on** for `go_fish`.
- If you re-signed or rebuilt the binary, macOS may consider it a new app
  and silently revoke the permission until you re-grant it.
- Check the binary's stderr. Launched as a Login Item or via `open` it
  goes to the system log (`log stream --predicate 'process ==
  "go_fish"'`). To capture it to a file, run the bundle's executable
  directly from a terminal, e.g.
  `~/Applications/go_fish.app/Contents/MacOS/go_fish >~/Library/Logs/go_fish.err.log 2>&1`.

### Cmd+Tab silently does nothing (system switcher also doesn't appear)

Most likely a hotkey failed to register. Another app may already own
the same shortcut. Run the bundle's executable from a terminal and look
for `could not register hotkey`:

```sh
pkill -x go_fish; ~/Applications/go_fish.app/Contents/MacOS/go_fish
```

When the Cmd hotkeys don't all register, go_fish leaves the system's
Cmd+Tab switched on, so the Dock's switcher appears instead.

### Thumbnails are missing / all entries show app icons

Grant Screen Recording permission. After granting, you must quit and
re-launch go_fish — macOS only re-checks the permission at process start.

### A window appears in the grid that I can't activate

Some sandboxed apps return AX window elements that don't accept
`kAXRaiseAction`. go_fish will still call `activateWithOptions:` on the
owning app, which usually brings *some* window of that app forward but may
not be the exact one you selected. Known offender: certain Electron apps
in unusual states.

### An app shows up as "not responding"

The app didn't reply to go_fish's AX windows query within the per-app
budget (100 ms by default — see `ax_app_timeout` in `windows.h`). The most
common causes are an app stuck waiting on disk/network, mid-launch
initialization, or an in-progress modal that hasn't fully realized. The
placeholder tile lets you still bring the app forward — clicking it
calls `activateWithOptions:` on the process, which often unsticks the
event loop. If you want to be more aggressive: right-click the Dock icon
and choose Force Quit, or `kill <pid>` from a shell.

### Cascade All didn't move some windows

`Cascade All` writes `kAXPositionAttribute` on each window, but some apps
refuse position writes (fixed-UI tools, full-screen apps that don't
expose `AXFullScreen`, certain Electron apps). Skipped windows are
written to go_fish's error output with their app name, title and the
AX error code; a summary line at the end reports `placed N of T`.
Full-screen apps are best-effort un-fullscreened first
(via the undocumented `AXFullScreen` attribute) — works for Safari,
Mail, most Apple apps; not for every third-party.

### After granting permissions, it still complains

Permissions are tied to the binary's signing identity. For an ad-hoc
signed binary (what `make` produces without a certificate), that identity is
the **CDHash** — a hash of the binary's bytes. Every rebuild produces
different bytes, so a fresh CDHash, so macOS treats it as a new app and
re-prompts.

The System Settings UI shows one entry per path, so you'll see the
go_fish row still toggled **on** — but that's the previous CDHash's
grant. The OS is waiting on permission for the current binary.

**To fix once:** in **System Settings → Privacy & Security → Accessibility**,
select the go_fish row and click the **−** button to remove it entirely.
Do the same under **Screen Recording**. Run `make install` again and relaunch.
The next prompt will create a fresh entry that matches the running binary,
and it'll stick until the next rebuild.

**To stop the cycle:** stop using ad-hoc signing. Either
(a) build once and don't rebuild, or
(b) sign with a stable identity (Developer ID, or the self-signed code-
signing cert that `make cert` creates). See [BUILD.md](BUILD.md) →
*Code signing* for both options.
