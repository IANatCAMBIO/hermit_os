# Building Browser

The goals every Hermit OS app has (building, signing, `install`, `clean`,
`test-build`) come from `lib/make/app.mk`, whose first comment lists what an
app's Makefile can set; this app's own Makefile holds the rest.

## Toolchain

- macOS 14.0 (Sonoma) or later; built and tested on macOS 26.
- Apple clang from the Xcode Command Line Tools (`xcode-select --install`);
  Xcode itself is not needed and there is no Xcode project.
- GNU make (the one in the Command Line Tools).
- `sips` and `iconutil` (in macOS) build the app icon.

The build uses `-Wall -Wextra -Werror=unguarded-availability
-mmacosx-version-min=14.0` and is expected to produce no warnings;
`make test-build` enforces that.

## Dependencies

| Dependency | Why | How to get it |
|---|---|---|
| `lib/shared_ui` in this repository | tables, tool panels, commands, the split view, the look constants (compiled in from `../../lib/shared_ui/src`) | part of the `hermit_os` checkout |
| `lib/shared_data` in this repository | the shared Hermit OS database module (`../../lib/shared_data/src/shared_db.c`) | part of the `hermit_os` checkout |
| `lib/vault_fill` in this repository | what Browser and Vault say when Browser fills from Vault (`../../lib/vault_fill/src/vault_protocol.h`, header only) | part of the `hermit_os` checkout |
| MacPorts `sqlite3` | the database (the system's library lacks what shared_data needs) | `sudo port install sqlite3` |
| MacPorts `pkgconf` | finds sqlite3 | `sudo port install pkgconf` |
| WebKit, Cocoa, UniformTypeIdentifiers, Security, Network frameworks | in macOS (Security holds the Keychain, for card numbers, and the certificate parsing; Network makes the TLS handshake Connection Info reports the version of) | — |
| `openssl` (system LibreSSL or MacPorts) | only `make test-features`, to mint a self-signed certificate for the certificate test | in macOS |
| `python3` | only `make test-features`, as a local HTTP server for the favicon, loading, prefetch and redirect tests | in macOS (Command Line Tools) |
| `curl` | only `make test-features`, as the client of the control socket test (the same client the skill uses) | in macOS |

The Makefile looks for `pkg-config` on `PATH` and falls back to
`/opt/local/bin/pkg-config`. Change shared code in lib/ of this repository,
never in a local copy: both modules are compiled from source every build.

## Layout

```
src/            the app: C core (store, url_input, filter_list, firefox_import,
                browser_paths, downloads, user_agent, http)
                and Objective-C UI (browser_window, library_window,
                settings_window, websites_pane, cookies_pane, bookmarks_bar,
                favicons, reader_mode, downloads_popover, blocker_popover,
                automation_popover, adblock, plugins, autofill, vault, control,
                cookie_import, certificate_panel, commands, session, ui_util,
                app_delegate, main)
src/plugin_api.h  the native plugin ABI (ships with the app's sources)
resources/      Info.plist, help.html, new_tab.html, app_icon.png (the app
                icon, a transparent 1024 px PNG; lib/make/app_icon.mk
                packs it into build/app_icon.icns), browser.entitlements
tools/          seed.c (sandbox data)
plugins/example a script plugin to copy
skill/          SKILL.md, the Claude Code skill for the control socket
                (make install copies it to ~/.claude/skills/hermit-browser)
tests/          check.h, unit/, features/ (with acid3_test.m), ui/
docs/images/    the README's screenshot
dev/            sandbox data for make run and the tests (not in git)
```

`VERSION` feeds `CFBundleShortVersionString`; `src/identity.h` names the
app and its bundle id; every metric lives in `src/look.h`.

## Targets

| Target | What it does |
|---|---|
| `make` | build `Browser.app` in this app's folder, incrementally (header dependencies via `-MMD -MP`; every object also depends on the Makefile) |
| `make run` | build, seed the sandbox if it is empty, and launch on it: `HERMIT_SHARED_DB=dev/data/shared_data.db`, `BROWSER_DATA_DIR=dev/data/browser` |
| `make seed` | (re)create the sandbox database with a few bookmarks and visits (`tools/seed.c`) |
| `make install` | build; install the skill (`install-skill`); if `~/Applications/Browser.app` is running, SIGTERM it (SIGKILL after 5 s); replace it; reopen if it was running. No `sudo` |
| `make install-skill` | copy `skill/SKILL.md` to `~/.claude/skills/hermit-browser/SKILL.md`, so Claude Code knows the control socket |
| `make clean` | remove `build/` and the bundle |
| `make clean-dev` | remove the sandbox and test data under `dev/` |
| `make test` | `test-build`, `test-unit`, `test-features`, `test-ui` |
| `make test-build` | a from-scratch build with zero warnings; `plutil -lint` on Info.plist; the executable present; `codesign --verify` |
| `make test-unit` | `tests/unit/*_test.c` linked against the C core alone: the URL parser, the store on a scratch database, the filter-list converter, the Firefox importer on a made-up profile, the download record, the user-agent table, the core's shared helpers (trimming, list growth, paths), the control socket's HTTP subset |
| `make test-features` | `tests/features/*_test.m` against every app object but `main.o`: the content blocker merging lists offline (a rule two lists share written once, an exception in one cancelling another's block, the rules of earlier versions cleared away, a change taken back dropping the recompile, two changes in a row compiled once more), per-site allowance and custom lists, and the user's choices on a site (a domain allowed, one blocked, a hidden element) proved in a web view holding the blocker's rule lists and kept across a restart; the plugin loader with script plugins and a native plugin built from `tests/features/test_plugin.c`; autofill, filling from Vault by real clicks on its fill buttons against a stand-in for Vault, the certificate panel on a minted certificate, the favicon store against a local `python3 -m http.server`, the fall back from a guessed `https://` to `http://`, link prefetching, the question before a page with ads leaves for another site, the open tabs coming back at the next launch, and the control socket driven with `curl --unix-socket`: tabs, the outline and its refs, actions, text, eval, screenshots, the console, a dialog answered while a click waits on it, cookies, history, bookmarks, refused routes and the switch |
| `make test-ui` | `tests/ui/ui_check.m`: builds the real windows in-process on a scratch database, checks the chrome (titled window, expanded icon-only toolbar, every toolbar item visible, the lock in the address item, the shield, the ⋯ menu's contents, the Settings ▸ Toolbar choice reaching the toolbar with the address field kept), the bookmarks bar (its buttons, the overflow arrow and wheel scrolling, where a folder's menu drops), tab sorting against the tab bar on screen, the downloads popover, the shield's popover over a page whose image a test rule list blocks (WebKit's report of the block, the badge on macOS 26, the site switch at the top, a ticked checkbox per blocked item and an allow from one, the Eraser hiding by id, classes and an ancestor's place, Esc, and Restore Hidden), the Settings sections and their controls, the window resizing (General only wider, the Autofill tables sharing a taller window and keeping its height), the title-bar and user-agent settings reaching a window, the Library's rows, that closed windows are released, that every command is in the menu bar with no shortcut used twice, and writes light and dark PNG snapshots to `dev/snapshots` |
| `make test-acid3` | loads http://acid3.acidtests.org/ in a WKWebView configured as the app's and prints the score and the page's own report (needs the network; not part of `make test`) |

The test targets are never dependencies of `make`, `make run` or
`make install`; run them at release time. Every test works on a scratch
folder of its own under `dev/test`, with both environment variables
pointing inside it, and refuses to run otherwise, so the real database is
never touched.

## Code signing

The bundle is signed with the first "Apple Development" identity in your
keychain, or ad hoc if there is none; override with
`make CODESIGN_IDENTITY="…"`. It has the hardened runtime, so that no other
program can start Browser with a library of its own inside and ask Vault for
sign-ins as Browser. `resources/browser.entitlements` allows what Browser
needs under it: the camera and microphone, for pages you allow, and
libraries signed by others (library validation off), which native plugins
and MacPorts' SQLite are. macOS enforces this only with System Integrity
Protection on: with it off, as the mods in `mods/` need, a library can still
be put into any app.

## Platform notes

- **No Liquid Glass.** `Info.plist` sets `UIDesignRequiresCompatibility`,
  so on macOS 26 the windows keep the pre-26 appearance that the Hermit OS
  apps are drawn for.
- **Camera, microphone and screen.** `Info.plist` carries
  `NSCameraUsageDescription` and `NSMicrophoneUsageDescription`: without
  them WebKit refuses every `getUserMedia`. A `WKWebView` also hides
  `navigator.mediaDevices` until the private preferences
  `mediaDevicesEnabled`, `mediaStreamEnabled`, `peerConnectionEnabled` and
  `screenCaptureEnabled` are set (by key, as `developerExtrasEnabled` is),
  and screen sharing reaches the app only through WebKit's private
  `_webView:requestDisplayCapturePermissionForOrigin:…` delegate method.
  The hardened runtime also asks for the camera and audio-input
  entitlements (`resources/browser.entitlements`). The app is not
  sandboxed.

- **WebKit has no C API on macOS.** The engine is reached through the
  Objective-C `WKWebView` and its delegates; everything that needs no
  object is C.
- **The control socket** (`src/control.m`) is a Unix socket in
  `Hermit OS/run` (a sandbox's data directory) speaking a strict HTTP/1.1 subset (`src/http.c`: one request
  per connection, Content-Length bodies, `Connection: close`), so
  `curl --unix-socket` is the whole client. A Unix socket path is at most
  103 bytes; a data directory too deep for that (a test sandbox) puts the
  socket in `$TMPDIR` instead, and `browser_control.socket_path` says
  where. Page-side work runs in WebKit's client content world, where a
  page can neither see nor replace it; the console hook has to live in the
  page's world, since that is where the console is. Both scripts are
  installed only while the switch is on (`install_user_scripts:`), in the
  main frame only: a hook in every frame cost every ad iframe's
  `console.log` a `JSON.stringify` and a message to the app.
- **A spare web content process** is kept started with WKProcessPool's
  private `_warmInitialProcess` (checked with `respondsToSelector:`)
  after each navigation commits, so a new tab or a cross-site navigation
  takes it instead of waiting for a launch: a new web view's first load
  went from about 85 ms to about 65 ms (measured, macOS 26).
- **Fetching ahead** (Settings ▸ Loading) switches two of WebKit's
  features, `LinkPrefetchEnabled` and `SpeculationRulesPrefetchEnabled`,
  through WKPreferences' private `_features` and `_setEnabled:forFeature:`
  (checked with `respondsToSelector:`; a WebKit without them does
  nothing). WebKit acts on speculation rules only on `https` pages, for
  links to the page's own origin, and only on their `prefetch` part
  (measured, macOS 26).
- **The shield's count** follows blocks at most every
  `browser_look_blocker_report_s` (0.25 s): an ad-heavy page reports
  hundreds of blocks while it loads, and each notice revalidated the
  toolbar.
- **What the blocker stopped** reaches the app through one method of
  WebKit's private navigation delegate protocol,
  `_webView:contentRuleListWithIdentifier:performedAction:forURL:`
  (`WKNavigationDelegatePrivate.h`), which WebKit calls on any delegate
  that implements it, once per rule list that acted on a load; the
  action object's `blockedLoad` is read by key, since the header is not
  public. Nothing else tells the app of a block: a blocked load leaves no
  Resource Timing entry and no console message the page can see (measured,
  macOS 26).
- **An item allowed on a site** is an `ignore-previous-rules` rule
  matching its address with or without a query (WebKit's pattern dialect
  has no alternation, so `([?].*)?$`; every character the dialect gives a
  meaning is escaped, since one rule WebKit refuses fails its whole list)
  appended to the merged network list, after every filter list's blocks,
  because such a rule cancels only the blocks before it in its own rule
  list (measured, macOS 26: an exception in one list leaves a block from
  another in force). So an allow, and taking one back, recompiles the
  merge: on macOS 26 the default set takes about 50 s and peaks near
  700 MB in the app's process while WebKit compiles. The merge's stamp
  records a fingerprint of the allows it was compiled with, so a launch
  knows whether the compiled rules are current. Hidden elements need no
  such thing and live in a small rule list of their own
  (`browser-user.cos`).
- **A page opening another app** (`zoommtg:`, `mailto:`) without a link
  click is told apart from one run by the user's click through
  `WKNavigationAction`'s private `_isUserInitiated`, asked only where it
  answers; without it every such request asks first.
- **A page with ads leaving for another site by itself** is told from the
  user's own move by `WKNavigationAction`'s private `_isUserInitiated`,
  `_isRedirect` and `_mainFrameNavigation` (a load Browser began is its
  `pending_navigation`); where any is missing nothing is asked. WebKit
  drops the user's load when the page shown tries to leave again, even if
  that try is refused, so a page the user kept has its timers stopped when
  they go elsewhere.
- **The shield's and the Downloads button's red badges** are AppKit's
  `NSItemBadge`, macOS 26 only;
  it draws correctly with `UIDesignRequiresCompatibility` set. Earlier
  systems show the count in the tooltip alone.
- **Content rule lists** are compiled by `WKContentRuleListStore` into
  `BROWSER_DATA_DIR/rules`: every enabled filter list merged into one
  `merged.net` and one `merged.cos`, a rule in more than one list written
  once (`filter_converter`), found again on the next launch through
  `merged.stamp` beside the list texts, which records each text's size
  and date, the allows' fingerprint and the converter's version
  (`FILTER_CONVERTER_VERSION` in `filter_list.h`: raise it with any change
  to what a filter line converts to, or the rules an older build compiled
  stay in force until a list's text changes). Merged, an exception in one list
  (uBlock's Unbreak list) cancels a block from another, and WebKit checks
  each load against two lists instead of two per filter list: a page of
  3,000 loads took about 90 ms of blocking work with the default set kept
  apart and 15 ms merged (macOS 26). Rule order does not change matching
  speed, since WebKit compiles every pattern into one automaton; only
  blocks before exceptions matters. The per-list rule lists and stamps of
  earlier versions are removed at launch. WebKit refuses an empty list,
  so an empty half is not compiled. WebKit's regular-expression dialect
  refuses alternation, lookahead and counted quantifiers, so the converter
  screens regex rules and, if WebKit still refuses the merge, converts it
  once more without them.
- **Reordering window tabs** (Sort Tabs) goes through
  `NSWindowTabGroup removeWindow:` and `addTabbedWindow:ordered:`, never
  touching the shown tab. Measured on macOS 26: `insertWindow:atIndex:`
  and a bare `addTabbedWindow:` on a window already in the group change
  `tabGroup.windows` but leave the tab bar on screen as it was and hide the
  moved windows; a removal followed by `addTabbedWindow:` redraws the bar,
  but re-adding the shown window lays its content out twice (a visible
  flicker), and with two tabs the bar hides and returns while one is out,
  so a blank third window holds the bar open meanwhile. A re-added tab is
  ordered in again when picked. `make test-ui` reads the bar's own buttons
  and counts the shown content view's relayouts to prove it.
- **A menu dropped from a button** with `popUpMenuPositioningItem:atLocation:inView:`
  takes its point in the button's coordinates, and `NSButton` is flipped,
  so `(0, height)` is the lower-left corner; the menu's first item lands
  at the point and its rounded window runs 5 pt above that (measured on
  macOS 26, `browser_look_bookmarks_bar_menu_pad`). `make test-ui` reads
  the menu's window from the window list while the menu tracks, through
  a timer in the tracking run-loop mode, then cancels it.
- **Native plugins** are `dlopen`ed into the app; `tests/features` builds
  one with `clang -dynamiclib` exactly as a plugin author would.
- The seed tool and the tests create their scratch database with
  `shared_db_open`; the app itself opens an existing one only
  (`shared_db_open_existing`), as Tasks does, because Hermit OS Database
  Manager owns the file. Browser needs schema 211 or later (`browser_bookmark` as a
  tree: a folder is a row with no URL, every row names its parent; and
  `browser_site`'s camera, microphone, screen and popups permission
  columns); opening an older database migrates it in place (a 209 file's
  folder paths become folder rows, a 210 file's sites gain the permission
  columns at the default), after which the other Hermit OS apps must be
  rebuilt against the same `shared_data` to open it.
- **The fill button's icon** is Vault's menu bar icon, scaled by the build
  from `apps/vault/resources/menu_bar_icon.png` into `vault_icon.png` in
  the bundle: change it there, for both apps.
- **Filling from Vault.** Vault (`apps/vault`) serves the entries itself
  (`apps/vault/src/browser_fill.m`) over the protocol in
  `lib/vault_fill/src/vault_protocol.h`, which both apps include. It
  recognises Browser by bundle identifier (read from `src/identity.h` by
  Vault's Makefile), signing certificate and hardened runtime, so build and
  install both
  with the same `CODESIGN_IDENTITY`, and again after changing it; signed
  ad hoc, Vault serves no one, since anyone can claim an identifier.
  `HERMIT_VAULT_SOCKET` moves the socket at both ends for tests;
  `tests/features/vault_test.m` puts a stand-in for Vault there, so it
  needs no Vault.
- **Card numbers never touch the database.** `autofill.m` keeps them as
  generic-password items in the login Keychain (service
  `io.camb.hermit.browser.card`, account = the card's row id,
  `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`). The feature test writes
  and removes an item under a negative id so it never collides with a real
  card; the first run may ask for Keychain access on an unsigned build.
