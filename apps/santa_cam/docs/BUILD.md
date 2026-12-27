# Building Santa Cam

The goals every Hermit OS app has (building, signing, `install`, `clean`,
`test-build`) come from `lib/make/app.mk`, whose first comment lists what an
app's Makefile can set; this app's own Makefile holds the rest.

## Toolchain

- macOS 14 (Sonoma) or later; the deployment target is 14.0.
- Apple clang from the Xcode Command Line Tools (tested with Apple clang
  21). The full Xcode IDE is not needed.
- Frameworks, all part of macOS: Cocoa, AVFoundation, CoreImage, CoreMedia,
  CoreVideo, QuartzCore and Vision. No third-party libraries.

## Layout

| Path | What |
|---|---|
| `src/motion.[ch]` | The motion detector, in plain C |
| `src/watcher.[hm]` | The camera, the decision to take a picture, and saving it |
| `src/watch_window.[hm]` | The window, its toolbar and the command table |
| `src/main.m` | App delegate and menu bar |
| `src/identity.h` | The app's names, read by the Makefile too |
| `resources/Info.plist` | Bundle metadata, with the camera permission's wording |
| `resources/app_icon.png` | The icon, 1024 px |

The camera, Vision and menus are Objective-C because their APIs are.

## Targets

| Target | Effect |
|---|---|
| `make` | build `SantaCam.app`, signed with the first "Apple Development" identity in the keychain, else ad hoc |
| `make run` | build and open the app |
| `make install` | build and copy to `~/Applications`; a running copy is stopped first and reopened |
| `make clean` | remove `build/` and the bundle |
| `make clean-dev` | remove `dev/`, the tests' scratch data |
| `make test` | the four below |
| `make test-build` | a from-scratch build without warnings, and a sound bundle |
| `make test-unit` | the motion detector on drawn images |
| `make test-features` | from Start Watching to a saved picture, on made-up frames |
| `make test-ui` | the window, with snapshots in `dev/snapshots` |

No test opens the camera. None shows Vision a real person either: try that
by walking past.
