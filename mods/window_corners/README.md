# window_corners

An [Ammonia](https://github.com/CoreBedtime/ammonia) tweak that gives every
rounded window on macOS 26 Tahoe one fixed corner radius, chosen at build time.
The default is 5 points. It is built with the other tweaks but not installed
with them: `make install` in this folder does that.

**Read "Without the tweak" first.** macOS 26 has a built-in override for the
same value, set with one `defaults` command, and that is the better route for
any non-zero radius. The tweak only earns its place for square corners (a
radius of 0), which the override cannot express.
It is a deliberately small replacement for
[apple-sharpener](https://github.com/aspauldingcode/apple-sharpener): the same
end result for windows, without the CLI, the live on/off and radius control,
the notification channels, the persisted preferences and the Dock module.

## What it changes

Every window that AppKit rounds gets the fixed radius: document and app
windows, sheets, alerts and other dialogs, open and save panels, utility and
inspector panels, and windows with toolbars. Windows that AppKit does not round
(menus, popovers, tooltips and other borderless windows) are not touched, so
they keep drawing their own shapes. Full-screen windows stay square, as they
are on a stock system. The window shadow follows the new shape.

## Without the tweak

AppKit 26 reads a global user default before it computes any window radius,
and returns it directly when it is non-zero:

```sh
defaults write -g NSConvolutionOverride1 -float 5    # regular windows
defaults write -g NSConvolutionOverride2 -float 5    # utility and inspector panels
```

Set **both**. `NSConvolutionOverride1` is consulted for regular windows and
`NSConvolutionOverride2` for utility windows (`-[NSThemeFrame
_convolutionOverride]`, called first thing in `_getCachedWindowCornerRadius`).
Setting only the first is a common trap: every regular window changes while
utility and inspector panels — tool windows, inspectors, and floating
reminder/notification panels (anything created with
`NSWindowStyleMaskUtilityWindow`) — keep the stock Tahoe radius and look
wrong next to the rest. A value of 0 is treated as "not set", so the override
cannot produce square corners. Apps launched after the default is written pick it up; logging out
and back in covers everything, including the system agents that Ammonia never
injects into (authentication dialogs, notification alerts), which this tweak
cannot reach. To revert:

```sh
defaults delete -g NSConvolutionOverride1
defaults delete -g NSConvolutionOverride2
```

A companion default restores the pre-Tahoe sidebar, which otherwise floats
as a glass panel inset from the window edge:

```sh
defaults write -g NSSplitViewItemSidebarDefaultsToFloatingAppearance -bool false
```

Neither default needs Ammonia, a build, or a rebuild to change the value.

## How it works

AppKit computes a window's default radius in one private method,
`-[NSThemeFrame _getCachedWindowCornerRadius]`, and derives the corner mask,
the corner path, the shadow shape and the safe-area insets from its answer.
The tweak replaces that method. When the original answer is positive it
returns the fixed radius instead and writes it into the frame's cache ivar, so
AppKit's own change detection sees consistent values and never schedules an
extra mask rebuild. When the original answer is zero it is returned unchanged.

That is the entire tweak: one method replacement, no observers, no timers, no
window enumeration, no state beyond the original implementation pointer and
the ivar offset. It does not touch the style mask, the titlebar or any
toolbar, so it coexists with titlebar tweaks that hook other methods.

## Prerequisites

* macOS 26 on Apple silicon (built for `arm64` and `arm64e`).
* Ammonia installed and working.
* Xcode Command Line Tools (`clang`).

## Install

```sh
make                 # 5 points; RADIUS=12 for the look of Sequoia
make install         # invokes sudo itself
make run             # relaunches Finder; other apps pick it up when relaunched
```

Run these as yourself, not under `sudo`. `make install` installs the default
blacklist only if no blacklist is already there, so edits made directly in
the tweak directory survive a reinstall.

The radius is compiled in. `make RADIUS=0` gives square corners and any
non-negative number of points works; `make` notices a changed value and
rebuilds, then run `make install` again. Logging out and back in relaunches
everything at once.

## The radius of macOS Sequoia

AppKit 26 still carries its pre-Liquid-Glass radius table for apps that run
without Liquid Glass. Asked through that path (`+[NSThemeFrame
_cornerRadiusForWindowType:window:]`), it reports 12 points for the
`regularwin` type used by document and app windows and 10 points for utility
windows. Tahoe's own default is 16 for regular windows and 26 for sheets and
alerts, which is why Liquid Glass windows look noticeably rounder.

## Choosing the processes

Ammonia injects a tweak into every GUI app unless the tweak's `.blacklist`
names the executable. `resources/window_corners.dylib.blacklist` excludes the system
shell processes, where a problem would take down the session rather than one
app:

```
Dock
WindowManager
loginwindow
NotificationCenter
ControlCenter
SystemUIServer
Spotlight
```

Add an executable name per line to exclude more apps, then run
`make install-blacklist` and relaunch the app. If Ammonia runs with an
`ammonia.allowlist`, only the apps listed there are injected at all.

## Verify

After relaunching an app, its windows have the chosen radius, including its
alerts and sheets. If an app still shows stock corners, confirm the tweak is
mapped and look for its one possible error line:

```sh
lsof -p "$(pgrep -x Finder)" | grep window_corners
log show --last 5m --predicate 'eventMessage CONTAINS "window_corners"'
```

## Uninstall

```sh
make uninstall
```

then relaunch the affected apps, or log out and back in.

## Not covered

* The Dock's own background (upstream's Dock module hooks CALayer layout
  inside the Dock process; this tweak stays out of the Dock entirely).
* Windows whose corner mask comes from an `NSVisualEffectView` rather than
  the theme frame. AppKit asks the view for its mask radius in that case and
  never consults the method this tweak replaces.
* Rosetta (x86_64) apps; build with
  `make ARCHS="-arch arm64 -arch arm64e -arch x86_64"` if you need them.
