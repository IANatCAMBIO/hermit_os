# Building

The build and install goals come from `lib/make/tweak.mk`, which every tweak
here includes. The dylib is built in `build/`.

## Toolchain

* macOS 26 with Xcode Command Line Tools (`xcode-select --install`); tested
  with the clang shipped with Xcode 26 on macOS 26.6.
* No third-party libraries. The tweak is plain C over the Objective-C runtime
  (`libobjc`). It links AppKit without using a symbol from it, so dyld maps
  AppKit before the constructor runs and `NSThemeFrame` can be looked up by
  name even in apps whose main executable loads AppKit late.

## Targets

| target           | what it does                                                                 |
|------------------|------------------------------------------------------------------------------|
| `make`           | builds `window_corners.dylib` (arm64 + arm64e) with `RADIUS` compiled in (default 5) |
| `make RADIUS=n`  | same, with corner radius `n` points; a changed value triggers a rebuild      |
| `make run`       | relaunches Finder so it picks up or drops the installed tweak                |
| `make install`   | copies the dylib into `/private/var/ammonia/core/tweaks`, and the blacklist only if none is installed (invokes sudo) |
| `make install-blacklist` | replaces the installed blacklist with this repo's copy (invokes sudo) |
| `make uninstall` | removes the dylib and blacklist again (invokes sudo)                         |
| `make test`      | loads the dylib into a test program and checks its windows' radius           |
| `make clean`     | deletes the built dylib and the radius stamp                                 |

Run every target as yourself; the install targets call sudo only for the
steps that write into the root-owned tweak directory. `SUDO` can be
overridden, for example `make install SUDO="sudo -A"` to use an askpass
helper, or `make install SUDO=` when already root. `ARCHS` and `TWEAK_DIR`
are overridable the same way.

## Files

* `src/window_corners.c` — the tweak. A library constructor replaces
  `-[NSThemeFrame _getCachedWindowCornerRadius]` with a function that returns
  `WINDOW_CORNER_RADIUS` for windows AppKit rounds and keeps the cache ivar in
  step. `WINDOW_CORNER_RADIUS` is passed by the Makefile from `RADIUS`.
* `resources/window_corners.dylib.blacklist` — executables the tweak must not load into.
  Ammonia reads `<dylib>.blacklist` next to the dylib and injects everywhere
  else.
* `build/radius` — build stamp holding the radius the dylib was last built with,
  so `make RADIUS=n` rebuilds when `n` differs from the last build even
  though no source file changed. Generated and gitignored.

## Platform notes

* The hook relies on two private AppKit details: the method
  `_getCachedWindowCornerRadius` and the `double` ivar `_cachedCornerRadius`
  on `NSThemeFrame`. The ivar offset is read from the runtime at load time,
  never hard-coded. If either is missing or the ivar's type changes after a
  macOS update, the constructor logs one line to syslog and installs nothing.
* The dylib keeps the linker's `adhoc,linker-signed` signature. Do not run
  `codesign` on it: the tool-signed form is rejected at `dlopen` time by some
  hardened third-party processes.
* `make install` writes the dylib under a temporary name and renames it into
  place. Overwriting a dylib that a running app has mapped invalidates the
  signature the kernel already validated for that inode.
* To try the tweak without Ammonia, insert it into a fresh process:
  `DYLD_INSERT_LIBRARIES=$PWD/build/window_corners.dylib /System/Applications/TextEdit.app/Contents/MacOS/TextEdit`
