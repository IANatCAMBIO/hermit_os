# mods

Optional changes to macOS itself, none of them needed by the apps: each app
turns Liquid Glass off for itself, with `UIDesignRequiresCompatibility` in its
`Info.plist`. One is a small program:

| Directory | What it does |
|---|---|
| [`classic_cursor/`](classic_cursor/) | Puts the cursors of macOS 15 and earlier back. Needs neither Ammonia nor `sudo`. |

The rest are [Ammonia](https://github.com/CoreBedtime/ammonia) tweaks that restore classic
macOS window chrome on macOS 26 Tahoe; [`ammonia/`](ammonia/) is the loader
itself, a modified copy ([NOTICE](ammonia/NOTICE.md)). Each tweak is a small dylib that
Ammonia injects before `main()` runs, into the processes its whitelist names
or, for `window_corners`, every process its blacklist does not name. Nothing
on the system volume is modified, and any process a tweak's list excludes is
left completely untouched.

| Directory | Tweak dylib | What it does |
|---|---|---|
| [`classic_titlebar/`](classic_titlebar/) | `classic_titlebar.dylib` | Forces classic AppKit titlebars — opaque titlebar, visible traffic lights, centered title — for native AppKit, Electron and Catalyst apps. |
| [`firefox_titlebar/`](firefox_titlebar/) | `firefox_titlebar.dylib` | Centers the window title in Firefox browser windows, and changes nothing else about Firefox's chrome. |
| [`liquid_glass_off/`](liquid_glass_off/) | `liquid_glass_off.dylib` | Turns Liquid Glass ("Solarium") off per process, so whitelisted apps lay out and draw the way they did on macOS 15. |
| [`window_corners/`](window_corners/) | `window_corners.dylib` | Gives every rounded window one fixed corner radius chosen at build time (default 5 points; `RADIUS=0` for square corners). Not installed by default: macOS's own settings do the same, see [Window corners](#window-corners). |

Every folder but `ammonia/` has the same layout, and the same goals (`all`,
`run`, `install`, `uninstall`, `test`, `clean`; `classic_titlebar` has nothing
for `run` to do):

```
Makefile README.md
src/          the source
resources/    what is installed or built in: the whitelist or blacklist, the
              cursors
tests/unit/   a program that loads the built tweak and checks its own windows
tools/        developer programs
docs/         BUILD.md, and the README's images in docs/images/
build/        generated, gitignored
```

Read each README for how that mod works; this file covers the set.

Firefox gets its own tweak rather than a branch inside `classic_titlebar`
because it needs the title centering and nothing else — running it through the
generic tweak clears the window's full-size-content flag, and Gecko keeps
reserving its own titlebar strip, which leaves a blank band above the tab
strip.

## Prerequisites

For the tweaks (`classic_cursor` lists its own):

* macOS 26 (Tahoe) on Apple silicon — the dylibs are built for `arm64` and
  `arm64e`.
* Ammonia installed and working, which in turn requires SIP disabled
  ([how](../docs/DISABLING_SIP.md)) and the
  `-arm64e_preview_abi` boot argument set.
* Xcode Command Line Tools (`clang`).

## Build and install

```sh
make         # build everything here but ammonia
make install # set the window corners, install classic_cursor and three of the tweaks
```

Run both as yourself. Ammonia's tweak directory is root-owned, so each tweak's
`install` target invokes `sudo` itself and you are prompted once, rather than
running the build as root and leaving root-owned build products behind. If you
are already root, use `make install SUDO=` to skip the inner `sudo`.

Then relaunch the affected apps — injection happens at process launch, so
anything already running keeps whatever it was launched with. No reboot is
needed.

Other targets here: `make install-whitelist` (see below), `make test` (every
tweak's test; `liquid_glass_off`'s needs Ammonia installed), `make clean`, and
`make uninstall` (removes `classic_cursor` with its login item, every tweak
from the tweak directory, and the two window-corner settings). `make install`
does not set up `classic_cursor`'s login item: that is
`make -C classic_cursor install-agent`.

`classic_titlebar` was installed as `ClassicTitlebar` before. Its `make
install` removes the old dylib and carries the installed whitelist over.

### Window corners

`make install` sets two undocumented macOS settings that round every window's
corners to one radius, 5 points unless you give another
(`make install CORNER_RADIUS=8`; `make install-corners` sets them alone):

```sh
defaults write -g NSConvolutionOverride1 -float 5
defaults write -g NSConvolutionOverride2 -float 5
```

`classic_titlebar` follows them. Apps read them when they start. Should a
macOS update stop honouring them, the `window_corners` tweak does the same by
injection: `make -C window_corners install`, with `RADIUS=n` for another
radius.

Each tweak can also be built and installed on its own:

```sh
cd liquid_glass_off && make && make test && make install
```

## Choosing which apps a tweak applies to

Ammonia gates injection in two independent stages, and a tweak runs in a
process only if it passes both:

1. **Ammonia's own allowlist.** If `/private/var/ammonia/core/ammonia.allowlist`
   exists, Ammonia injects only into the executables it names. If that file is
   absent, Ammonia runs in role-based mode and injects into all GUI-role apps.
   This repository's package installs one, which names the apps on the
   whitelists below.
2. **The tweak's whitelist or blacklist.** Each tweak ships one sidecar,
   installed next to the dylib, listing one executable name per line.
   `classic_titlebar`, `firefox_titlebar` and `liquid_glass_off` ship a
   `<tweak>.dylib.whitelist` and load *only* into the processes listed there.
   `window_corners` ships `window_corners.dylib.blacklist` and loads into
   every process *except* those listed (by default the system shell
   processes: `Dock`, `WindowManager`, `loginwindow`, `NotificationCenter`,
   `ControlCenter`, `SystemUIServer`, `Spotlight`).

Matching is on the **executable** name — the binary inside the `.app`, not the
bundle identifier — and is exact and case-sensitive, matched against either the
full executable path or its last path component. So `Mail` matches
`/Applications/Mail.app/Contents/MacOS/Mail` but not `MailChimp` and not
`mail`. A bare name matches whether the app lives in `/Applications` or
`/System/Applications`. Use a full path only to disambiguate two apps that
ship an executable with the same name.

Keep system UI processes — `NotificationCenter`, `ControlCenter`, `Dock`,
`IOUIAgent`, `loginwindow` — off the `liquid_glass_off` whitelist. They have
no non-glass fallback and will render without backgrounds.

To change the targets, either edit the **installed** list in
`/private/var/ammonia/core/tweaks/` and relaunch the app, or edit the copy in
the tweak's `resources/` and run `make install-whitelist` (for `window_corners`,
`make -C window_corners install-blacklist`). An app that is new to the lists
has to be in `ammonia.allowlist` too, if there is one: add it to the installed
file, or to `ammonia/ammonia.allowlist` and run
`make -C ammonia install-allowlist`. Then relaunch the app.

`make install` deliberately never overwrites a whitelist or blacklist that is
already installed — it only puts the default in place when none exists — so
edits made directly in the tweak directory survive a reinstall of the dylib.
`make install-whitelist` and `make install-blacklist` are the explicit
overrides, and replace the installed lists with this repo's copies.

Keep whitelist and blacklist files to one bare executable name per line: Ammonia's per-tweak
list parser does not strip leading or trailing spaces and does not treat
`#` as a comment, so `  Finder` and `# Apple apps` both become entries that
simply never match.

## Verifying what is actually injected

Read the real mapped images rather than inferring from the whitelist:

```sh
lsof /private/var/ammonia/core/tweaks/classic_titlebar.dylib
vmmap <pid> | grep ammonia/core/tweaks
```

The strong check is differential: pick a process that one whitelist includes
and another excludes, and confirm only the expected subset is mapped.

## Temporarily disabling a tweak

Ammonia skips any tweak that has neither a `.whitelist` nor a `.blacklist`
sidecar, so renaming the sidecar out of the way disables the tweak without
touching the dylib:

```sh
cd /private/var/ammonia/core/tweaks
sudo mv classic_titlebar.dylib.whitelist classic_titlebar.dylib.whitelist.off
sudo mv window_corners.dylib.blacklist window_corners.dylib.blacklist.off
```

Relaunch an app and it comes up clean; rename the sidecar back and relaunch to
restore. Sidecars are read at each process launch, so no daemon restart is
needed either way.

## Credits

* [Ammonia](https://github.com/CoreBedtime/ammonia) by CoreBedtime provides
  the injection framework, and the frida-gum interceptor `liquid_glass_off`
  uses.
* `window_corners` is a deliberately small replacement for the window part of
  [apple-sharpener](https://github.com/aspauldingcode/apple-sharpener).
* `liquid_glass_off` began as
  [GoAwayLiquidGlass](https://github.com/YotsubaTamiko/GoAwayLiquidGlass) by
  Tamiko Yotsuba; see that directory's README for what changed.
