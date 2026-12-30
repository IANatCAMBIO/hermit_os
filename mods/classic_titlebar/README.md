# classic_titlebar

A small Ammonia tweak dylib that forces classic AppKit titlebars for whitelisted apps. Defaults ship with:

- Slack: `Slack`
- Apple Notes: `Notes`
- Calendar: `Calendar`
- Messages: `Messages`
- Reminders: `Reminders`
- Mail: `Mail`
- Terminal: `Terminal`
- Finder: `Finder`
- Claude: `Claude`
- Activity Monitor: `Activity Monitor`
- Connections: `Connections`
- Tasks: `Tasks`
- Files: `Files`
- Browser: `Browser`
- Hermit OS Database Manager: `hermit_db`

Slack and Claude are the Electron case; Notes, Calendar, Mail, Terminal, Finder, Activity Monitor, Connections, Tasks, Files, Browser and the Database Manager are native AppKit; Messages and Reminders are Mac Catalyst (base titlebar treatment only — see "How it works").

Targeting uses Ammonia's native per-tweak whitelist. The companion file `resources/classic_titlebar.dylib.whitelist` lists one entry per line, and Ammonia injects the dylib only when a line is an **exact match** for either the target process's full executable path (from `_NSGetExecutablePath`) or its last path component — never a substring, and never the bundle identifier. `Slack` therefore matches `/Applications/Slack.app/Contents/MacOS/Slack` but not `Slack Helper (Renderer)`, and a bare executable name works whether the app lives in `/Applications` or `/System/Applications`. Use a full path only when two different apps share an executable name. To target additional apps, add the executable name to the installed whitelist, and to Ammonia's own allowlist if there is one ([how](../README.md#choosing-which-apps-a-tweak-applies-to)), and relaunch the app.

## Build

```sh
make
```

This produces `build/classic_titlebar.dylib`. The linker auto-applies an `adhoc,linker-signed` signature, which is what macOS's page validator accepts at dlopen time. Do not re-sign with `codesign --sign -` — it rewrites the signature into a tool-signed form that gets rejected on load in some processes (e.g. Slack will SIGKILL with `Invalid Page`).

## Install for Ammonia

```sh
make install
```

`make install` won't overwrite an existing whitelist; the default whitelist is only installed if no whitelist file is present, so edits made directly in the tweak directory survive a reinstall. (It was called `ClassicTitlebar` before; installing replaces that copy and keeps its whitelist.) To push a changed whitelist from here, run `make install-whitelist`.

Or manually:

```sh
sudo mkdir -p /private/var/ammonia/core/tweaks
sudo install -o root -g wheel -m 755 build/classic_titlebar.dylib /private/var/ammonia/core/tweaks/
sudo install -o root -g wheel -m 644 resources/classic_titlebar.dylib.whitelist /private/var/ammonia/core/tweaks/
```

Then relaunch the whitelisted apps.

## Uninstall

```sh
make uninstall
```

then relaunch the affected apps. Build details are in [docs/BUILD.md](docs/BUILD.md).

## How it works

Each target window gets the base treatment and, depending on its NSWindow subclass, the native or the Electron one on top; a Catalyst window gets the base treatment alone. The classification happens at runtime, so adding a new app to the whitelist requires no code changes.

Panels, popovers and windows under 320 × 200 are left alone. So are sheets and native windows the app itself made without a title bar (a splash screen, an overlay, full-screen video); only Electron's frameless windows are given one.

**Base treatment — applied to every target window.** Forces a standard titled NSWindow with `FullSizeContentView` stripped, ensures the titlebar is opaque and the title is visible, unhides the traffic-light buttons, and centers the title. macOS 26 leading-aligns titles under the Liquid Glass appearance unless the window has a Preference-style toolbar or a leading titlebar accessory; the tweak swizzles `-[NSThemeFrame _defaultTitlebarTitleRect]` to return AppKit's centered rect for target windows and re-runs the title layout when a window's title field was placed before the swizzle applied. A native app keeps its toolbar, subtitle and titlebar accessories.

**Native treatment — applied additionally to AppKit windows that are neither Electron's nor Catalyst's.** Puts the toolbar in a row of its own below the titlebar (`NSWindowToolbarStyleExpanded`) and turns on the toolbar's own customization, so that right-clicking it offers Customize Toolbar… and Icon / Text display, and the choice is saved.

**Sharp-corner overrides.** If `NSConvolutionOverride1` is set (`defaults write -g NSConvolutionOverride1 -float 5`), the window shape follows it but the classic titlebar outline is a CoreUI image with the stock radius baked in, which leaves a grey crescent in the top corners. While the override is active, the tweak hides the `borderLayer` of `_NSTitlebarDecorationView`'s `CUIWindowFrameLayer` on target windows and strokes the faint 1px top-edge highlight itself, following the override radius, so the titlebar fill reaches the corner and the line stays. This needs `-framework QuartzCore` (already in the Makefile).

**Electron treatment — applied additionally when the window is an `ElectronNSWindow`.** Electron treats its NSWindow as frameless and renders chrome in HTML; this branch undoes that:

1. Routes `-[ElectronNSWindow contentRectForFrameRect:]` through `-originalContentRectForFrameRect:` (Electron's preserved copy of the standard AppKit implementation). This is the load-bearing fix — AppKit and Chromium both then see a properly-inset content rect, so the contentView sits below the titlebar instead of extending behind it.
2. Strips any `NSToolbar`, `subtitle`, and `titlebarAccessoryViewController` set by Electron — they're vehicles for custom chrome, not real native UI.
3. Constrains `NSTitlebarContainerView` to 28pt and re-centers the traffic-light buttons. Slack re-inflates the container on web-content reloads via direct frame manipulation, so this is enforced inside a `setFrame:` swizzle on the container class. No periodic polling.

The Electron branch only runs when `ct_is_electron_window()` returns true.
