# Browser

![Browser](docs/images/screenshot.png)

Browser is a small web browser for macOS that takes Safari's place in the
Hermit OS desktop: Apple's WebKit engine under a plain Objective-C and AppKit
window, with native window tabs, bookmarks and history kept in the shared
Hermit OS database beside Notes and Tasks. It ships with a built-in content
blocker that runs uBlock Origin's filter lists inside WebKit's own
network process, and it takes plugins: a folder with a script, a style
sheet or a C library, no store and no signing.

## Quickstart

**Prerequisites**

- macOS 14.0 (Sonoma) or later
- Xcode Command Line Tools: `xcode-select --install`
- SQLite and pkgconf: `sudo port install sqlite3 pkgconf` with MacPorts, or
  `brew install sqlite pkgconf` with Homebrew, which also needs the two
  `export` lines in the [Hermit OS README](../../README.md#prerequisites).
  Use the same one for every Hermit OS app
- Hermit OS Database Manager, which creates and maintains the shared
  database Browser stores its bookmarks and history in

**Clone and build.** Browser compiles in the `shared_ui` and `shared_data`
modules from source, from `lib/` in the Hermit OS repository:

```sh
git clone https://github.com/IANatCAMBIO/hermit_os.git
cd hermit_os/apps/browser
make install
```

`make install` builds the bundle and copies it to
`~/Applications/Browser.app` (per-user; no `sudo`). Re-running it replaces
the previous copy, quitting and reopening a running Browser.

| Command | What it does |
|---|---|
| `make` | build `Browser.app` in this app's folder |
| `make run` | build, then launch on sandbox data under `dev/` |
| `make install` | build, then install to `~/Applications` |
| `make test` | release checks: a warning-free build, the unit, feature and interface tests |
| `make clean` | remove `build/` and the bundle |

See [BUILD.md](docs/BUILD.md) for the toolchain, dependencies and every target.

## First run

Launch from `~/Applications`. Browser asks for no permission and changes
nothing about the system.

**The shared database.** Bookmarks, history and settings live in the
Hermit OS database at `~/Library/Application Support/Hermit OS/shared_data.db`,
the file Notes and Tasks use. Browser does not create it: if it is
missing, Browser says so and quits, and Hermit OS Database Manager makes it.
Browser brings the database to schema 212 (its tables, each site's
permissions among them); Notes, Tasks and Database Manager built before
that schema refuse the file until they are rebuilt from current sources
and reinstalled.

**Filter lists.** On first launch the content blocker downloads its
default filter lists (a few megabytes) into
`~/Library/Application Support/Hermit OS/browser/filters` and, once they
are all in, compiles them together into one set of WebKit rules in the
background; blocking starts when that is done, in about a minute. Each
launch then checks for newer lists and asks before updating (Settings ▸
Content Blocking can update them without asking, or skip the check).

**Default browser.** Browser registers for `http` and `https` links. To
make it the default, choose it in System Settings ▸ Desktop & Dock ▸
Default web browser. This is the only system setting involved, and it is
the system's own.

**Automation.** Nothing outside Browser can drive it until you turn on
Settings ▸ General ▸ "Allow automation over the control socket". While it
is on, programs running as your user (Claude Code, through the skill
`make install` put in `~/.claude/skills/hermit-browser`) can read and act
on every tab, cookie and history row through a socket only your account
can open. A tab's status bar shows each request made of it, and every
tab an agent acts on carries a red banner above the page naming the
agent and its process until you switch automation off; reading cookies,
history or bookmarks shows as a passing message in the status bar. Tools ▸
Automation, or the antenna in the toolbar, opens a popover with the switch
(on for the length of an agent's help), this session's requests, and an
export of them to a `.log` file.

**Vault.** Only if you use it (the Hermit OS password manager in
`apps/vault`, a fork of MacPass): install Vault too, signed with the same
certificate, then tick Settings ▸ Autofill ▸ "Fill sign-in forms and
one-time codes from Vault". See the [user guide](docs/USER_GUIDE.md#vault).

## Uninstalling

Everything is reversible:

1. If Browser is the default browser, choose another in System Settings ▸
   Desktop & Dock ▸ Default web browser.
2. Quit Browser and delete `~/Applications/Browser.app`.
3. Delete `~/.claude/skills/hermit-browser` (the Claude Code skill).
4. To remove its data, delete `~/Library/Application Support/Hermit OS/browser`
   (filter lists, compiled rules, plugins, site icons, the saved session
   and the downloads list), `~/Library/WebKit/io.camb.hermit.browser` (site
   data) and `~/Library/HTTPStorages/io.camb.hermit.browser*` (cookies).
   Saved card numbers are Keychain items named
   `io.camb.hermit.browser.card`. In the shared database, the
   `browser_bookmark`, `browser_history`, `browser_site`,
   `browser_address` and `browser_card` tables can stay: the other apps
   ignore them.

## Features

- **Built-in content blocking, uBlock's lists.** Browser converts uBlock
  Origin's default filter lists (EasyList, EasyPrivacy, uBlock's own,
  Peter Lowe's) into WebKit content rules, so blocking happens in WebKit's
  network process before a request leaves the machine, with no extension,
  no page script and no per-request callback. The toolbar's shield counts
  what was blocked on the page, lists each blocked item so you can allow
  it on that site, and has an Eraser that hides what you click; Settings picks the lists and adds your own.
- **Appear as another browser.** Sites that turn away an unknown browser
  can be shown Safari's (the installed version), Chrome's, Firefox's or
  Edge's User-Agent string, or one of your own, from Settings ▸ General.
- **Tabs come back, even after a crash.** The open windows and tabs,
  Back lists and all, are kept on disk as you browse and reopen at the
  next launch, after a quit or a crash. Background tabs load only when
  you click them.
- **A toolbar you choose.** Settings ▸ Toolbar takes buttons out or gives
  Reader and Sort Tabs buttons of their own; the ⋯ menu always stays.
- **Plugins without a store.** A plugin is a folder with a `plugin.ini`
  naming a JavaScript file, a style sheet, or a C dynamic library built
  against a four-function ABI (block or redirect navigations, see pages
  load, keep settings). Settings lists them and switches each on and off.
- **Bookmarks and history in the shared database.** The same SQLite file
  as Notes and Tasks, so Database Manager backs them up and other Hermit OS
  apps can read them. The Library window edits bookmarks in place and
  searches history; the address field completes from history as you type.
  A bookmarks bar under the toolbar, as in Files, showing the Bookmarks
  Toolbar folder; folders nest, and the Library files bookmarks by drag
  and drop; site icons in the address field, tabs, bars and lists, and
  one click in the Library fetches the ones still missing.
- **Reader mode.** ⇧⌘R, or Show Reader in the ⋯ menu, lays the page's
  main text over it in a clean column, nothing else, and brings the page
  back as it was.
- **Import from Firefox.** File ▸ Import from Firefox… brings a profile's
  bookmarks (folders kept), history (visit counts and dates merged),
  cookies (so you stay signed in) and saved addresses over, reading copies
  of Firefox's databases so Firefox can stay open.
- **Autofill without a password manager built in.** Saved addresses and
  payment cards fill forms from a menu under the field, or on demand with
  ⌥⌘A and ⌥⌘C. Card numbers live in the macOS Keychain, not in the
  database; passwords are left to the password manager you already use.
- **Vault, without auto-type.** With Vault running, a small chest
  button beside each user name, password and one-time code field fills it
  straight from the site's Vault entry: no keystrokes to go astray. Off
  unless you turn it on.
- **Native tabs, private windows.** Tabs are macOS window tabs (drag them
  between windows, ⌃⌘Tab cycles). A private window keeps no history and
  forgets its cookies when its last tab closes.
- **Small and standards-adherent.** The engine is the system's WebKit, so
  pages render as in Safari and the app adds a few hundred kilobytes. It
  scores 97/100 on Acid3, the same as Safari, Chrome and Firefox: the
  three remaining tests assert behaviour the DOM and Selectors
  specifications reversed after the test was written (`make test-acid3`
  shows them).
- **Tabs sorted by site.** Sort Tabs by Domain, in the ⋯ menu and the
  Window menu, puts a window's tabs in A to Z order of their domains.
- **Downloads that open in Files.** Show Downloads in the toolbar's ⋯ menu lists
  what you downloaded, each with a link that shows the file in the Files
  app rather than the Finder.
- **Drivable by Claude Code.** With Settings ▸ General ▸ "Allow automation
  over the control socket" on, Browser answers HTTP on an owner-only Unix
  socket: tabs, a page's outline and main text, clicks and typing by
  reference, JavaScript, screenshots, fetches with the page's cookies,
  cookies, history and bookmarks. `make install` adds the Claude Code skill
  that teaches it; `curl --unix-socket` is the whole client. Off by
  default.
- **The usual rest.** Find in page, per-site zoom, a press and hold on
  Back or Forward for the tab's list of pages, downloads to
  ~/Downloads, Save Page As (web archive), Print, View Source, HTTP
  authentication, file uploads, and a search engine of your choice for
  words typed in the address field.

The complete reference is [USER_GUIDE.md](docs/USER_GUIDE.md).

## License

BSD 3-Clause; see [LICENSE](../../LICENSE).
