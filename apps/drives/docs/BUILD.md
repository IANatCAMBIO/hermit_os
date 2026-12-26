# Building Drives

The goals every Hermit OS app has (building, signing, `install`, `clean`,
`test-build`) come from `lib/make/app.mk`, whose first comment lists what an
app's Makefile can set; this app's own Makefile holds the rest, with the
extension.

## Toolchain

- **Compiler**: clang (ships with Xcode Command Line Tools; Xcode is not needed)
- **Languages**: Objective-C with ARC, and C11
- **Platform**: macOS 14+

## Dependencies

No external libraries: Cocoa, FileProvider, Security, ServiceManagement,
UniformTypeIdentifiers and UserNotifications, and `lib/shared_ui` from this
repository. Tools it uses, all part of macOS:

| Tool | Used for |
|------|----------|
| `log` | reading what File Provider logs |
| `pluginkit` | making the extension known to macOS |
| `sips`, `iconutil`, `plutil`, `codesign` | building and signing the bundle |

## Build

```sh
make          # builds Drives.app
make run      # builds and opens it
make install  # to $(INSTALL_DIR) (default ~/Applications); restarts a running copy
make clean    # removes Drives.app and build/
make icon     # draws the icon again, with tools/draw_icon.c (about 40 seconds)
```

## Two programs

`Drives.app` holds a second program,
`Contents/PlugIns/drives_provider.appex`: a File Provider extension, which
macOS starts when a mounted drive is used, whether or not the app runs.

- **The extension is sandboxed**, as macOS requires, with only network access
  (`resources/extension.entitlements`). The app is not.
- **It is signed first**, then the app around it.
- **They share the sign-in through the login keychain.** The item's access
  list names both programs. An app group or a shared keychain group would need
  a provisioning profile; an access list does not. macOS recognises the programs by their signature, so sign with a
  certificate (`CODESIGN_IDENTITY`), not ad hoc.
- **They share nothing else.** What the extension has to know of a mount is
  in the mount's identifier (`src/mount_ident.h`).
- **Everything named after the app** is in `src/identity.h`, which the Makefile
  reads too. To try a build beside an installed copy, change the identifiers
  there.

macOS runs an extension only from an app it knows, and forgets it when the app
is replaced, so Drives registers it again with `pluginkit -a`
when it is missing (`src/mounts.m`).
`pluginkit -m -v -p com.apple.fileprovider-nonui` shows which copy macOS uses.

## Tests

None of the test targets is a dependency of `all`, `run` or `install`.

```sh
make test           # all of the below
make test-build     # clean rebuild with no warnings, plutil -lint, codesign --verify
make test-unit      # names, versions, errors, the sign-in's page and answer, when a mount is stuck
make test-features  # the extension's every operation; mounting, links, unmounting
make test-ui        # the windows, built in-process; snapshots in dev/snapshots
```

No test signs in, reaches Google, mounts anything or touches the keychain:
`tests/fakes.h` stands in for Google Drive, the sign-in and macOS's mounts.
Each test program gets a scratch home folder under `dev/test`, and stops if it
is given any other. Signing in, and a real mount, are tried by hand.

## The extension's log

```sh
/usr/bin/log stream --predicate 'subsystem == "io.camb.hermit.drives.provider"'
```

It has each listing, upload, download and change with its time, and every
failure. Names of files are private in it; Google's ids are not.

## Source layout

```
src/
  In the app and in the extension:
  credentials          the client and the sign-in, in the keychain
  google_session       access tokens
  drive_client         the Google Drive API
  drive_file           a file, as the API describes it
  mount_ident          a mount's identifier: which drive, and how

  The extension only:
  provider_extension   what macOS asks for: items, contents, changes, pictures
  provider_enumerators listing a folder; what has changed
  provider_mount       one mount: the files met so far
  provider_item        a file as macOS is told of it
  provider_error       Google's errors in macOS's terms
  provider_health      what fails, in the log; telling macOS when trouble is over
  package              packages (.band, .app), sent and fetched whole
  folder_cache         listings kept for a moment, and read ahead

  The app only, without an interface:
  google_sign_in       signing in, in the browser
  loopback_server      where the browser comes back to
  mounts               the mounts macOS has
  mount_links          their symbolic links
  mount_health         whether they answer
  provider_log         File Provider's part of the system log
  process_usage.c/h    processor and memory use, by program
  drive_library        all of it together: the drives, and what is done to them

  The app, on lib/shared_ui:
  main.m, app_delegate launch, menus, and the table of commands
  identity.h, look.h   names; sizes, colours and timings
  app_prefs            the user defaults
  main_window          the window and its commands
  drive_pane           its list
  activity_window      Activity, with graph_view's graphs
  settings_window      Settings
  stuck_notice         the notification
resources/
  Info.plist, extension_info.plist   bundle metadata (names and versions stamped by make)
  extension.entitlements             the extension's sandbox
  app_icon.png                       the app icon, 1024 px
  menu_bar_icon.png                  the cask alone, 128 px
  docs.png, sheets.png, …            pictures of Google's documents, for the extension
tests/
  check.h, fakes.h                   the scratch home folder; the stand-ins
  unit/drives_test.m                 test-unit
  features/provider_test.m, library_test.m   test-features
  ui/ui_check.m                      test-ui
tools/draw_icon.c      draws the icon, with lib/icon_draw
VERSION                the bundle version; edit it to change it
```
