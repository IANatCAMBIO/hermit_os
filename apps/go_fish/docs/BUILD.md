# Building go_fish

The goals every Hermit OS app has (building, signing, `install`, `clean`,
`test-build`) come from `lib/make/app.mk`, whose first comment lists what an
app's Makefile can set; this app's own Makefile holds the rest.

## Requirements

- macOS 14 or later (`LSMinimumSystemVersion` is 14.0); developed and tested on
  macOS 26, arm64
- Xcode Command Line Tools (`xcode-select --install`) — provides clang,
  `sips`, `iconutil`, `codesign`, and the macOS SDK
- No third-party dependencies: the build is pure Objective-C against system
  frameworks
- `lib/shared_ui` from the Hermit OS repository (`../../lib/shared_ui` from
  this folder, or set `SHARED_UI_DIR`): the Settings window every Hermit OS
  app shares (`shared_settings.m`) and the helpers it is built with
  (`shared_ui.m`, `shared_tool_panel.m`) are compiled in from source

## Build

Source code lives under `src/`. The `Makefile` in this folder drives
everything:

| Target        | What it does                                                     |
| ------------- | ---------------------------------------------------------------- |
| `make`        | Compile `./src` → `./go_fish.app` and sign it (the default target) |
| `make run`    | `make`, then `open go_fish.app`                                  |
| `make cert`   | One-time: create the local signing cert so permissions survive rebuilds |
| `make install` | Build and copy to `~/Applications`; a running copy is stopped first and reopened |
| `make test`   | A from-scratch build without warnings, then the switcher state-machine tests (`make test-unit` runs these alone) |
| `make clean`  | Remove `go_fish.app` and `build/`                                |

```sh
make                     # compiles ./src → ./go_fish.app
open go_fish.app         # or: make run
```

The build does three things:

1. Compiles everything in `src/` and the shared interface modules into `build/`, and links `go_fish.app/Contents/MacOS/go_fish`.
2. Assembles the rest of the bundle: `Contents/Info.plist` (from
   `resources/Info.plist`, with the names in `src/identity.h`, the version and
   the build date stamped in) and, in `Contents/Resources`, `app_icon.icns`,
   `app_icon.png` and `maui.png`. The icon is built from the *same*
   `resources/app_icon.png` the menu bar uses, by the repository's shared
   `lib/make/app_icon.mk`: `sips` renders the ten required sizes into
   `build/app_icon.iconset` and `iconutil` packs them into
   `build/app_icon.icns` (referenced via `CFBundleIconFile` in the plist). The
   PNG is 512 px, so the 1024 px rendition is upscaled. Because the
   hook is a transparent black silhouette it reads well on light backgrounds
   and faintly on dark ones — swap in a backed PNG if you want more contrast.
3. Signs the bundle — with the local `go_fish Dev` certificate if `make cert`
   has been run, else with the first "Apple Development" identity in the
   keychain, else ad-hoc. See [Code signing](#code-signing); the
   difference decides whether your Accessibility grant survives the rebuild.

The bundle (rather than a bare binary) is what makes go_fish launch as a Login
Item with no Terminal window; see
[USER_GUIDE.md](USER_GUIDE.md#auto-launch-on-login-start-at-boot).

The build is incremental against real prerequisites: each source has its own
object in `build/`, so editing one recompiles that one, and editing a header
recompiles the files that include it; the bundle is then assembled and signed
again. A change to the `Makefile`, `VERSION` or `lib/make/app.mk` recompiles
everything. Use `make clean` for a from-scratch rebuild.

For console logs, run the executable inside the bundle directly instead of
using `open`:

```sh
./go_fish.app/Contents/MacOS/go_fish
```

### What it links against

The `FRAMEWORKS` variable in the `Makefile` lists these system frameworks:

- `Cocoa` — NSApplication, NSPanel, NSImage
- `UniformTypeIdentifiers` — used by the shared interface code
- `Carbon` — `RegisterEventHotKey` (the switch shortcuts)
- `ApplicationServices` — Accessibility (AX) API
- `CoreGraphics` — modifier state, window listing, screen capture
- `CoreServices` — `LSSharedFileList` (the **Start at boot** Login Items entry)

`CGWindowListCreateImage` was obsoleted in the macOS 15 SDK headers, so the
build does **not** reference it directly. Instead `private_api.m` resolves it at
runtime via `dlsym(RTLD_DEFAULT, "CGWindowListCreateImage")`. The symbol is
still shipped in `CoreGraphics.framework`; if Apple eventually removes it,
thumbnails will fall back to app icons and the program will keep working.
The long-term migration is to ScreenCaptureKit.

`CGSSetSymbolicHotKeyEnabled`, the private call that switches the system
Cmd+Tab and Cmd+\` off while go_fish runs, is resolved the same way. If it
ever goes missing, the system shortcuts stay on and win over go_fish's
hotkeys, and they would have to be turned off in System Settings.

`MFLAGS` has `-Wno-deprecated-declarations` because both the `dlsym`'d
capture path and the `LSSharedFileList` login-item calls are formally
deprecated but still functional. (`SMAppService` is the modern login-item
API and would work now that go_fish ships as a bundle, but `LSSharedFileList`
remains in place as the lighter-touch change.)

## Tests

```sh
make test-unit
```

`tests/unit/switcher_test.m` exercises the switcher state machine in
`src/switcher.m`. It links that file against **stub** `gf_*` backend functions
defined in the test itself — it deliberately links nothing else of the app — so the
tests need no Accessibility permission, no window server, no built bundle, and
have no side effects on your desktop. The binary lands in `build/`.

The stub for `gf_enumerate_windows_async` parks the completion block instead of
dispatching it, which lets a test decide exactly when an in-flight window
snapshot "arrives". That is the point of the suite: since enumeration moved off
the main thread, there is an interval where the switcher is neither open nor
closed, and the orderings that land inside it (hotkey released before the
snapshot arrives, Escape before it arrives, extra Tab presses before it
arrives, a stale snapshot racing a live one) are the ones worth pinning down.
They were unreachable while enumeration blocked the main thread.

## Troubleshooting builds

### `'CGWindowListCreateImage' is unavailable: obsoleted in macOS 15.0`

Means something calls the function directly. Call it through
`g_cg_window_list_create_image` (`private_api.h`), which is looked up with `dlsym`.


### `ld: framework not found`

Install / reinstall the Command Line Tools:

```sh
sudo xcode-select --install
```

### Cross-architecture build

clang produces a universal binary directly — add both arches to the compiler
command, which compiles and links. No need to edit the `Makefile`; a
command-line variable overrides the assignment inside it:

```sh
make clean
make CC="clang -arch arm64 -arch x86_64"
```

To make it the permanent default, add `CC = clang -arch arm64 -arch x86_64`
to the `Makefile`, below the line that includes `app.mk`.

## Code signing

macOS remembers granted Accessibility / Screen Recording permissions
**per signing identity**. What "identity" means depends on how the
binary is signed:

| Signing method                    | TCC identity                | Survives rebuild? |
| --------------------------------- | --------------------------- | ----------------- |
| Unsigned                          | binary path (loose)         | Unreliable; usually re-prompts |
| Ad-hoc (`codesign --sign -`)      | **CDHash** (content hash)   | **No** — content changes → CDHash changes → re-prompt |
| Self-signed cert from Keychain    | cert's identity             | Yes               |
| Developer ID Application          | Team ID + bundle/binary ID  | Yes               |

### Stable identity via `make cert` (recommended)

Run this **once** per machine:

```sh
make cert
```

It creates a self-signed code-signing certificate named `go_fish Dev`,
imports it into your login keychain, and marks it trusted for code signing —
the same result as walking through Keychain Access → Certificate Assistant,
without the clicking. On first use `codesign` may ask to use the keychain;
choose **Always Allow**.

From then on every `make` detects the certificate and signs with it, so the
Accessibility and Screen Recording grants persist across rebuilds. `make cert`
is idempotent — if the certificate already exists it reports that and does
nothing.

Rebuild once after creating the cert. That run changes the signing identity,
so macOS will prompt for permissions one final time; subsequent rebuilds keep
them.

### Without a certificate

If `go_fish Dev` is absent, `make` signs with the first "Apple Development"
identity in the keychain, which is stable too. If there is none, it falls back
to an ad-hoc signature. This needs no setup, but **every rebuild re-prompts** for
Accessibility and Screen Recording, because the CDHash changes with the
content. The symptom is documented in [USER_GUIDE.md](USER_GUIDE.md) → *After granting
permissions, it still complains*.

### Developer ID

If you have an Apple Developer account, sign with your Developer ID instead —
same effect as the self-signed cert, plus the binary will work on machines
other than yours:

```sh
codesign --sign "Developer ID Application: …" --options runtime --force --deep go_fish.app
```

After switching signing identities (ad-hoc → self-signed, self-signed →
Developer ID, etc.), remove the old go_fish entry from System Settings →
Privacy & Security → Accessibility (and Screen Recording) once.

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
  CoreGraphics at runtime), downscaled to the largest tile the
  attached displays can show, and LRU-cached by `CGWindowID`
- **Activation** — `kAXMinimizedAttribute = false` + `kAXRaiseAction` +
  `NSRunningApplication.activateWithOptions:`; macOS handles the Space
  switch as a side-effect
- **Optional auto-launch** — the **Start at boot** setting adds the
  enclosing `go_fish.app` bundle to the per-user Login Items list via the
  `LSSharedFileList` session list. Registering the *bundle* (not the bare
  binary) is what lets it launch with no Terminal window: LaunchServices
  runs a `.app` directly, whereas a loose Unix binary in Login Items is
  hosted by Terminal.app. The binary tracks permission-failure attempts
  in `~/Library/Application Support/Hermit OS/go_fish/attempts.txt`. The
  launch after the 3rd failed preflight gives up cleanly (`exit 0`), so a
  missing grant can't re-prompt on every login.

## Project layout

```
go_fish/
├── README.md
├── Makefile               # build / sign / cert / run / install / test / clean
│                          #   No auto-launch by default — that's opt-in via the
│                          #   "Start at boot" toggle in Settings once go_fish runs
├── go_fish.app            # the built bundle (produced by make)
├── build/                 # objects, the icon and test binaries (make clean removes)
├── docs/
│   ├── USER_GUIDE.md
│   └── BUILD.md
├── VERSION                # the bundle version, stamped into Info.plist by make
├── resources/
│   ├── Info.plist         # bundle metadata (LSUIElement); make adds names, version, icon
│   ├── app_icon.png       # app icon and menu-bar hook, loaded from the bundle
│   └── maui.png           # About panel's picture, loaded from the bundle
├── tests/
│   └── unit/
│       └── switcher_test.m  # switcher state machine vs. stub gf_* backend
└── src/
    ├── identity.h         # the app's names, read by the Makefile too
    ├── main.m             # entry point, permission preflight with 3-attempt
    │                      #   backoff (attempts.txt), runs NSApp
    ├── switcher.h         # declares the switcher event entry points
    ├── switcher.m         # switcher state machine: gf_on_hotkey / gf_on_commit /
    │                      #   gf_on_cancel / gf_set_selection / gf_on_close /
    │                      #   gf_on_focus / gf_toggle_sort
    ├── backend.h          # what the switcher and main.m call (gf_* functions)
    ├── app.m              # permissions and the run loop
    ├── hotkeys            # Cmd+Tab, Cmd+` and Escape; the modifier release
    ├── windows            # every app's windows, by Accessibility, in parallel
    ├── mru                # which window was used last
    ├── thumbs             # thumbnail captures and their cache
    ├── panel_view         # the grid's layout, drawing and mouse
    ├── panel              # the grid's window: entries, show, update, hide
    ├── activate.m         # bring a window forward, close it, quit its app
    ├── arrange.m          # Minimize All, Cascade All, the cascade and tile buttons
    ├── overrides          # names and icons the user gives windows
    ├── prefs              # the settings, as the running switcher reads them
    ├── settings_window    # Settings (lib/shared_ui's window)
    ├── status_menu        # the hook in the menu bar and its menu
    ├── login_item.m       # Start at boot
    └── private_api        # calls macOS has no public header for
```

### Internal surface (backend.h / switcher.h)

A name without an extension is a pair, `.h` and `.m`; the header has what the
other files use of it.

The seam between the switcher state machine (`switcher.m`) and the rest
(the backend) is a small C surface worth knowing if you're editing either side:

- `switcher.h` — the event entry points the backend calls when the user acts:
  `gf_on_hotkey`, `gf_on_commit`, `gf_on_cancel`, `gf_set_selection`, `gf_on_close`,
  `gf_on_focus`, `gf_toggle_sort`. They own the live window list and the selected
  index. All are called on the main thread, and none of them block on window
  enumeration — `gf_on_hotkey` starts the snapshot and returns.
- `backend.h` — the `gf_*` functions `switcher.m` and `main.m` call to drive the
  UI and query window state:

- `gf_enumerate_windows_async(filter_pid, done)` — the snapshot call used on the
  hotkey path. Runs the AX fan-out off the main thread and invokes `done` back
  on the main queue, handing over ownership of the list. Must be *called* on
  the main thread: the snapshot opens by seeding and reading the MRU list,
  which is main-thread state. Keeping the fan-out off the main thread matters
  because the hotkey handler and the modifier-release poll run there — blocking
  it delays the release that signals a quick switch.
- `gf_enumerate_windows(out_count, filter_pid)` — the blocking form, same
  main-thread requirement. Used only where blocking is already the shape of the
  operation: the bulk-arrangement actions, which then spend far longer moving
  windows than enumerating them.
- Internally both share one implementation, split in two:
  `gf_enumerate_prologue` (main-thread-only; the `CGWindowList` pass, the MRU
  seed it feeds, and an immutable MRU snapshot) and `gf_enumerate_ax` (thread-
  agnostic; reads only those immutable dictionaries). `gf_enumerate_ax`
  parallelizes per-app AX queries via `dispatch_apply` on the global
  `USER_INTERACTIVE` queue; each worker writes into its own pre-allocated slot
  and a single-threaded merge phase assembles the output buffer in stable app
  order, so window ordering and `fallback_z` are identical to the pre-parallel
  implementation. Each window's four attributes (minimized, subrole, title,
  identifier) come back in one round trip via
  `AXUIElementCopyMultipleAttributeValues` rather than four. The 100 ms messaging timeout is set on the application
  element *and* on each window element — it binds to the object it is called
  on, not to the app's whole element tree, so setting it once on the app would
  leave per-window reads running at the global default. Unresponsive apps
  surface as a single `unresponsive=1` entry with `ax_ref=NULL`.
- `gf_activate_window(ax_ref, pid, minimized, windowless)` — un-minimize + raise
  + activate. Accepts `ax_ref=NULL` for unresponsive placeholders (falls back to
  app-only activation via `NSRunningApplication`). With `windowless=1` it also
  sends the app a reopen Apple event, as a Dock-icon click would, so the app
  creates its default window.
- `gf_close_window(ax_ref)` — presses the window's AX close button. Caller keeps
  ownership of `ax_ref`.
- `gf_quit_app(pid)` — graceful terminate, used to "close" a windowless app
  placeholder, which has no window to close.
- `gf_minimize_all()` / `gf_cascade_all()` — menu-bar bulk actions.
- `gf_focus_app(pid, arrange)` — minimize everything not belonging to `pid`,
  then un-minimize that app's windows and cascade (`GF_ARRANGE_CASCADE`) or
  tile (`GF_ARRANGE_TILE`) them. Backs the per-tile `⧉` and `⊞` buttons, each
  shown when its *Show … button in grid* checkbox is enabled in Settings.
- `gf_get_sort_mode()` / `gf_toggle_sort_mode()` — grid sort order, 0 = MRU,
  1 = alphabetical by app. The toggle persists the new value and returns it.
- `gf_show_panel(data, selected)` — full panel show with resize + recenter.
  Waits out the remainder of the quick-switch window before drawing: the delay
  is measured from the hotkey *press*, so enumeration time is charged against
  it rather than added to it, subject to a small floor that keeps the panel
  from being ordered front in the same run-loop turn as a pending modifier-up.
- `gf_update_panel_entries(data, selected)` — in-place entry refresh
  (no resize/recenter); used after closing a window so the panel
  doesn't visually jump.
- `gf_update_selection(selected)` — fast-path selection change. Dirties
  only the previously-selected and newly-selected cells so mouse-hover
  redraws stay cheap with large grids.
- `gf_is_login_item_installed()` / `gf_install_login_item()` /
  `gf_uninstall_login_item()` — backing the **Start at boot** toggle. They
  add/remove the enclosing `.app` bundle in the per-user Login Items list via
  the `LSSharedFileList` session list. The target is derived from
  `_NSGetExecutablePath()` (resolved through `realpath`): if the executable
  sits at `<X>.app/Contents/MacOS/<exe>`, the bundle root `<X>.app` is
  registered so it launches with no Terminal window; run loose as a bare
  binary, it falls back to the bare executable.
  Matching is by resolved path, so a stale entry for a different location
  reports as not installed. Effective on next login; the current instance
  is left running.

Both images ship in the bundle's `Contents/Resources` and `status_menu.m` loads
them from there by name (`gf_bundle_png`): `app_icon.png` becomes the
menu-bar icon when `gf_run` installs the status item, and `maui.png` is the
About panel's picture. The executable run directly inside the bundle
(`./go_fish.app/Contents/MacOS/go_fish`) finds them; a copy of the binary
taken out of the `.app` runs without the menu-bar icon and About picture. To
swap the icon, replace `resources/app_icon.png` and rebuild: it is both the
app icon and the menu-bar icon. `status_menu.m` handles both source styles:

- **Transparent-background** images (PNG with alpha) — used as-is; the
  alpha channel already encodes the silhouette.
- **Opaque-background** images (JPEG, black-on-white) — `status_menu.m` maps
  luminance to alpha so the bright background becomes transparent.

In either case the result is set as a `template` `NSImage`, so AppKit
recolors it automatically for light/dark menu bars and click highlight.

`main()` runs on the process's main OS thread by definition, which is where
Cocoa's main run loop must live — so `gf_run()` simply takes over that thread
(via `[NSApp run]`) for the lifetime of the app.
