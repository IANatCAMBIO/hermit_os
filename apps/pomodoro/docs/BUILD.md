# Building Pomodoro

The goals every Hermit OS app has (building, signing, `install`, `clean`,
`test-build`) come from `lib/make/app.mk`, whose first comment lists what an
app's Makefile can set; this app's own Makefile holds the rest.

## Toolchain

- macOS 14 (Sonoma) or later; the deployment target is 14.0.
- Apple clang from the Xcode Command Line Tools. The full Xcode IDE is not
  needed.
- Frameworks, all part of macOS: Cocoa and AVFoundation.
- SQLite and pkgconf: `sudo port install sqlite3 pkgconf`. SQLite is linked statically, so the installed app does not need them.

## Layout

| Path | What |
|---|---|
| `src/pomodoro_state.[ch]` | The rules, in plain C: phases, counting, what ends when |
| `src/pomodoro_timer.[hm]` | Those rules on a real clock, with the options applied |
| `src/task_book.[hm]` | The open tasks, the one chosen and the logging, on `lib/shared_data` |
| `src/focus.[hm]` | Works Control Center's Do Not Disturb switch |
| `src/focus_keeper.[hm]` | When to switch it, and whose Do Not Disturb it is |
| `src/sounds.[hm]` | The ticking and the bell |
| `src/tomato_view.[hm]` | The tomato in the window |
| `src/timer_window.[hm]` | The window and its toolbar |
| `src/menu_bar_item.[hm]` | The tomato and the time in the menu bar, on `lib/shared_ui` |
| `src/settings_window.[hm]`, `src/app_prefs.[hm]` | Settings; the options and the task chosen |
| `src/app_delegate.[hm]`, `src/main.m` | Launch, the menu bar and the command table |
| `resources/ticking.mp3` | The ticking, which loops |
| `resources/app_icon.png` | The icon, 1024 px, drawn by `tools/draw_icon.c` |
| `tools/draw_icon.c` | Draws the icon |
| `tools/focus_tool.m` | Switches Do Not Disturb from the command line |

The clock, the windows and Accessibility are Objective-C because their APIs
are.

## Targets

| Target | Effect |
|---|---|
| `make` | build `Pomodoro.app`, signed with the first "Apple Development" identity in the keychain, else ad hoc |
| `make run` | build and open the app on the development database of Tasks (`apps/tasks/dev`), made first if there is none. The options are your own |
| `make install` | build and copy to `~/Applications`; a running copy is stopped first and reopened |
| `make clean` | remove `build/` and the bundle |
| `make clean-dev` | remove `dev/`, the tests' scratch data |
| `make icon` | draw `icons/pomodoro.png` (2048 px) again, and from it `icons/pomodoro.icns` and `resources/app_icon.png` |
| `make focus-tool` | build `build/focus_tool` |
| `make test` | the four below |
| `make test-build` | a from-scratch build without warnings, and a sound bundle |
| `make test-unit` | the rules |
| `make test-features` | the timer and its options, with a stand-in for Do Not Disturb; the tasks, in a scratch database |
| `make test-ui` | the app launched in-process, with snapshots in `dev/snapshots` |

The tests have a home folder and a database of their own under `dev/test`. None switches the
Mac's Do Not Disturb: try that with the app or `build/focus_tool`. Snapshots
are drawn off screen, where macOS 26 leaves the toolbar's glass white in dark
mode; on screen it is not.

## Platform notes

- **Signing.** macOS ties the Accessibility permission to the app's signature.
  With a certificate it survives rebuilds; ad hoc, it does not.
- **Control Center's identifiers.** `src/focus.m` goes by the `AXIdentifier`
  values of macOS 26: `com.apple.menuextra.controlcenter` (the menu bar item),
  `controlcenter-focus-modes` (Focus) and
  `focus-mode-activity-com.apple.donotdisturb.mode.default` (the switch).
  Escape, sent to Control Center's process, closes the panel; pressing the menu
  bar item again does not. If an update renames these, `build/focus_tool on`
  says which step failed. It runs under the terminal's Accessibility
  permission.
- **Why not the private API.** `DoNotDisturb.framework` loads, but its daemon
  turns away any program without
  `com.apple.private.donotdisturb.mode.assertion.client-identifiers`, an
  entitlement only Apple's own signature can carry.
