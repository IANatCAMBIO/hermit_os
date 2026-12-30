# AppCleaner user guide

The full reference. [README.md](../README.md) covers installing, the first run
and uninstalling; [BUILD.md](BUILD.md) covers building.

- [The window](#the-window)
- [The review panel](#the-review-panel)
- [Stub apps](#stub-apps)
- [Scan for Orphan Files](#scan-for-orphan-files)
- [Claude Code reviews the findings](#claude-code-reviews-the-findings)
- [What counts as an orphan](#what-counts-as-an-orphan)
- [Protected items](#protected-items)
- [Keyboard shortcuts](#keyboard-shortcuts)
- [The command line](#the-command-line)
- [How matching works](#how-matching-works)
- [Settings and files](#settings-and-files)

## The window

The toolbar has Delete, Scan for Orphan Files and, at the right, the switch
between the window's two forms. The one you leave it in is remembered.

- **The list** (default): the apps in `~/Applications` and `/Applications`,
  including those in subfolders, in a resizable window. Apple's `com.apple.*`
  apps and AppCleaner itself are left out, and refused when dropped. The trash
  button on a row deletes that app; Delete in the toolbar, **File > Delete App**
  (⌘⌫) or a right click deletes the selected ones (⌘- or ⇧-click for several).
  The list is read again when you come back to AppCleaner, and keeps your
  selection.
- **The dropzone** (View > Show Dropzone, ⌘L): a small window to drop one or
  more `.app` bundles on.

Either way AppCleaner first looks for the apps' files, which the window's title
says, and then shows them for review. One thing is scanned or deleted at a time.

## The review panel

The panel lists each app's bundle and every matched file on its own row with a
checkbox, size and full path. The bundle and the files that are certainly the
app's (its exact name or its whole bundle ID) start ticked. A partial match, a
company or team ID match, and a name another installed app has too start
unticked, because they may be another app's. Files carrying another installed
app's bundle ID, macOS's own (`com.apple.*`) and the `Hermit OS` folder, which
holds the data of all the Hermit OS apps, are never listed.

**Move to Trash** moves the ticked files, and is disabled while there are none.
Return, Escape and the close box are all Cancel. The panel can be resized (the
list grows with it) so long paths show in full; its width is remembered.

If one of the apps is open, AppCleaner asks to quit it first: an open app goes
on writing its files. One that does not quit within ten seconds, because it is
asking whether to save something, stops the deletion before anything is moved.
Launch agents and daemons among the files are unloaded before they are moved,
so that they do not run on until you log out. Quitting AppCleaner during a
deletion waits for it to finish.

How far the search goes is set in **Settings > Matching**: Strict (exact names;
the command's default), Enhanced (partial names; the app's default) or Deep
(also company and team ID; slower). They are the same three levels as the
command's `--sensitivity`. With Enhanced and Deep a yellow banner says that
unrelated files may be listed.

## Stub apps

Some Macs are managed by software (an MDM or a self-service tool) that puts
back any required app it finds missing, so a deleted app soon reappears.
Ticking **Leave a stub .app** at the bottom left of the review panel
stops that: once an app is in the Trash, an empty placeholder app with the
same name, bundle ID and version takes its place, so the management software
finds it still installed. The stub opens no windows and does nothing when
opened, and claims no file types or links. It stays in AppCleaner's list,
where its stone-block icon tells it from an app; delete it there like any app,
or drag it to the Trash.

The checkbox is enabled only while an app's bundle is ticked (a stub takes the
bundle's place, nothing else) and is remembered for the next time. If an app
could not be moved to the Trash, or AppCleaner may not write to its folder,
no stub is made there and a message lists where. The orphan scan never makes
stubs. The command line does the same with `remove --execute --stub`, or
`stub` on a path where an app used to be.

## Scan for Orphan Files

**File > Scan for Orphan Files (⇧⌘S)** works from the other end: instead
of the files one app owns, it looks for the files *no* installed app owns —
what dragging an app to the Trash leaves behind. It reads the places apps keep
files in (Application Support, Caches, Preferences, Containers, Group
Containers, Saved Application State, Application Scripts, HTTPStorages, WebKit,
Cookies, Internet Plug-Ins, LaunchAgents, LaunchDaemons,
PrivilegedHelperTools, Logs, package receipts), the top level of
`~/Library` and `/Library` themselves — plenty of apps keep their data in
`~/Library/<Name>` rather than under Application Support, `foobar2000-v2` and
`VirtualBox` among them — and the hidden directories under your home folder
(`~/.name`, `~/.config`, `~/.cache`, `~/.local/share`, `~/.local/state`). The
standard macOS folders in both Library directories are skipped by name.

A progress panel shows where it has reached; Cancel, or closing it, stops the
scan. The result
opens in the same window the uninstaller uses: a **bold heading per app**, with
the size, when it was last changed and how sure the match is, and under it
every file on its own row with a checkbox, its size and its full path. Bold
means "this is an app heading, the rows under it are its files" — ticking a
heading takes the whole group, ticking the last file of a group fills the
heading in. **Move to Trash** moves only what is ticked.

## Claude Code reviews the findings

The scan matches on filenames, which is enough to find candidates and not
enough to judge them: it cannot tell a dead app's preferences from a live
tool's credentials. So before anything is shown, the list (its 250 largest
groups, if there are more) goes to
[Claude Code](https://claude.com/claude-code) — the `claude` command, run with
`-p` — which is asked, for each group, which application it came from and
whether the files really are abandoned.

Two things come back:

- **A verdict.** A group Claude says is *not* abandoned is **dropped from the
  results**, not flagged. For example, it has ruled out
  `~/.config/gcloud` ("holds live OAuth credentials — deleting logs you out of
  every gcloud-authenticated workflow"), `~/.electrum` ("an unrecoverable
  private key store — losing it means losing any funds") and
  `~/Library/Caches/statsig-cache` ("Claude.app is still installed, so this is
  in-use cache"). The window says how many were ruled out.
- **A note**, shown in small type under that group's files: which app the
  files came from and whether removing them is safe.

This runs on every scan unless you turn it off in **Settings > Orphans**, and
takes a few minutes for a few hundred groups; the progress panel counts them,
and **Cancel** stops it. Worth knowing:

- Claude Code must be installed and signed in. AppCleaner looks in the usual
  places (`~/.claude/local`, `~/.local/bin`, Homebrew, MacPorts) and then asks
  your login shell, because a launched app inherits almost no `PATH`.
- **The file paths are sent to Claude**, which means off your Mac. The paths
  only, at most five of a group; nothing in the files is read. With the review
  turned off nothing leaves the Mac.
- Claude Code is run without tools, and without your `CLAUDE.md`, hooks, plugins
  and MCP servers: it can answer the question and do nothing else.
- AppCleaner clears Claude Code's own session variables (`CLAUDECODE`,
  `CLAUDE_CODE_*`) before running it. Without that, an AppCleaner started from
  a terminal that is itself inside a Claude Code session passes them on, the
  nested run takes itself for a child session, and it reports *Not logged in*
  however well signed in you are.
- It also clears any `ANTHROPIC_*` variable that is **set but empty**. Claude
  Code treats the presence of `ANTHROPIC_API_KEY` or `ANTHROPIC_AUTH_TOKEN` as
  "use an API key", stops consulting the keychain, then finds no key to use —
  and reports *Not logged in* with `authMethod: "none"`. An empty value is
  measurably worse than an absent one: empty reproduces that failure exactly,
  while a wrong-but-present key reports `api_key` instead. One with a value is
  your own API configuration and is passed through untouched.
- If Claude Code is missing, not signed in, or does not answer, the scan is
  still shown — unfiltered and without notes — and says why. A scan that took
  minutes is not thrown away because the review could not run.
- **A batch that reports no sign-in is tried again**, up to four times in all, eight
  seconds apart. Claude Code intermittently reports `authMethod: "none"` for a
  second or two at a time with its keychain entry present and readable
  throughout — measured on the machine this was built on, from a plain
  terminal as well as from inside AppCleaner, and not traceable to the
  environment, the launch method, `PATH`, the bundle, the code signature, the
  thread, or how many copies run at once. Sitting it out is free: that failure
  happens before any request is made, so a retry spends no tokens. Only that
  one failure is retried; a malformed answer would cost a real request to ask
  again, and is not transient, so it is reported instead.
- Claude Code prints *Not logged in* for two unrelated things, and AppCleaner
  tells them apart with `claude auth status`, which reads the stored sign-in
  without making a request. If that reports no account, there is nothing to
  sign in with and the advice is to run `claude` in Terminal. If it reports
  your account, the sign-in is fine and the server refused the credential the
  run actually used.
- **When the review fails, the whole exchange is written to
  `~/Library/Logs/AppCleaner/claude-review.log`**: both commands, their exit
  status, everything each printed, and what `claude auth status` reported. The
  fallback attempt's own debug output goes to `claude-debug.log` beside it.
  Claude Code redacts tokens from that output, so neither file holds a secret.
  Each run replaces the previous report, and the message names the path.
- It is a second opinion, not an oracle. It reads filenames, not files, and a
  group it never reached keeps the scan's own finding.

## What counts as an orphan

**Nothing is ticked when the window opens.** Uninstalling an app is something
you asked for, so what is certainly the app's starts ticked; here the program is
guessing which absent app each file belongs to, and a wrong guess ticked by
default is how a tool like this would lose your data. Everything goes to the
Trash, so a mistake can be put back. Each heading says `likely orphan` or
`possible orphan`:

- **likely** — the name is a bundle identifier (`com.vendor.app`), or the file
  sits somewhere only applications write (Containers, Preferences, receipts).
- **possible** — a plainly named folder in Application Support, Caches or Logs,
  or a hidden directory in your home folder. Command-line tools, drivers and
  macOS itself use names like these too.

To decide what still has an owner, the scan asks Spotlight for every
application bundle on the disk, walks `/Applications` and `~/Applications`
itself in case Spotlight's index is stale or switched off, reads the names of
the programs in the usual binary directories, and reads what **MacPorts and
Homebrew** report as installed (`/opt/local/var/macports/software`, and
Homebrew's `Cellar` and `Caskroom` under `/opt/homebrew` or `/usr/local`).
Software installed by a package manager is installed software, and is treated
exactly as an app in `/Applications` is: a package's name is often not the
name of the program it installs — the port that owns
`/Library/LaunchDaemons/org.macports.*.plist` is called `macports` while the
program on the path is `port` — and many packages install no program of their
own at all. Apple's own files, bare UUIDs
(which name no app), application bundles, shell and credential dotfiles
(`.ssh`, `.gnupg`, `.aws`, `.zshrc`, …) and a list of known macOS and
developer-tool caches are never offered.

One wrinkle in that: a package manager's inventory runs to hundreds of
libraries with terse names — `git`, `icu`, `nss`, `popt`. A name that short,
looked for *inside* other names, claims half the disk (`icu` sits inside
`ridiculousfish`), so a short package name only counts when it is the whole of
a name, while a distinctive one matches as an app does. If it cannot get a usable list of
installed apps it says so and scans nothing, rather than offering your whole
Library.

Two limits worth knowing: only the top level of each directory is considered,
so a dead app tucked inside a living vendor's folder
(`Application Support/Google/Chrome`) is not found — descending further would
start offering the working files of apps that are still installed. And an app
installed somewhere unusual that Spotlight has not indexed may have its files
reported; read the paths before ticking.

## Protected items

Items owned by root (an app installed with an administrator password, or its
package receipt under `/private/var/db/receipts`) cannot be moved by a normal
user. AppCleaner first moves every item to the Trash as you; the protected ones
are then moved together after one macOS administrator-password prompt ("AppCleaner
wants to make changes"), into your Trash and handed back to you so the Trash
empties normally. Finder is not involved, so Finder's Put Back is not recorded
for items moved this way. If something still cannot be moved, a message says why
and lists it; the usual causes are a cancelled password prompt or *App
Management* (System Settings > Privacy & Security), which has a button that
opens that pane. macOS offers no way to ask whether App Management is on, so
it is explained when a move fails rather than checked at launch.

## Keyboard shortcuts

| Shortcut | Action |
|---|---|
| ⇧⌘S | Scan for Orphan Files… |
| ⌘⌫ | Delete the selected apps |
| ⌘L | Show the dropzone, or the list |
| ⌘, | Settings |
| ⌘M | Minimize |
| ⌘W | Close the window, which quits AppCleaner |
| ⌘H, ⌥⌘H | Hide AppCleaner, Hide Others |
| ⌘Q | Quit |

## The command line

The `appcleaner` command is built next to the app; `sudo make install-cli`
puts it in `/usr/local/bin`. Its stubs take their stone-block icon from the
installed AppCleaner.app (where `make install` put it); with the app gone they
get the default app icon. **Unlike the app, it deletes for good: nothing
goes to the Trash.**

```
appcleaner list                  List installed apps with bundle sizes
appcleaner inspect <app>[,...]   Show app bundle + all matched leftover files
appcleaner remove  <app>[,...]   Remove app and leftovers (dry-run by default)
appcleaner stub    <app.app>[,...]  Place an inert placeholder at the given path
appcleaner caches                Analyze ~/Library/Caches and /Library/Caches
appcleaner logs                  Analyze ~/Library/Logs and /private/var/log
appcleaner du [path]             Disk usage breakdown (default: ~/)
```

`inspect`, `remove` and `stub` accept a comma-separated list
(`"Slack, Zoom,com.example.foo"`); each entry is processed in turn, and a
missing app does not stop the rest.

All destructive commands are **dry-run by default**. Pass `--execute` to
actually delete.

### Options

| Flag | Default | Description |
|------|---------|-------------|
| `--execute`, `-x` | off | Actually delete; without it nothing is removed |
| `--sensitivity=N` | 1 | 1=strict (exact match), 2=enhanced (substring), 3=deep (also company/team ID) |
| `--top=N` | 20 | Limit `du` output to top N entries |
| `--json` | off | JSON output (`list` only) |
| `--apple` | off | Include Apple's own apps |
| `--stub` | off | With `remove --execute`: leave an inert placeholder app where the app was |

### Examples

```sh
# See what would be cleaned for an app (no deletions)
appcleaner inspect Bartender

# Remove an app and leftovers (prompts for confirmation)
appcleaner remove "Bartender" --execute

# Remove several apps at once (one confirmation prompt per app)
appcleaner remove "Slack, Zoom, Bartender" --execute

# Show top 10 largest items in ~/Downloads
appcleaner du ~/Downloads --top=10

# Analyze caches without deleting
appcleaner caches

# Clean caches after reviewing
appcleaner caches --execute
```

### Notes

- `remove` requires confirmation before deleting anything — once per app
  when given a list.
- System files under `/Library` may require `sudo appcleaner remove ... --execute`.
- Sensitivity 3 is slower because it calls `codesign` for each scanned app.
  The leftover scan is the exception: it compares against every app on the
  disk at once, so it skips the team-ID check rather than run `codesign`
  hundreds of times. Everything else sensitivity 3 matches on still applies.
- The leftover scan is GUI-only; there is no `appcleaner` subcommand for it.

## How matching works

For each app, the tool builds a fingerprint from its bundle ID and name:

- **normalized name** — lowercase, alphanumeric only (`bartender`)
- **letters only** — alpha only, strips trailing version digits (`bartender` from `Bartender 6`)
- **bundle tail** — last two bundle ID components joined (`benchmarkprobartender`)
- **company** — middle bundle ID component (`benchmarkpro`)
- **full bundle** — all bundle ID components joined

Sensitivity 1 requires exact match; 2 allows substring; 3 also matches on
the company component and code-signing team ID. That is for entries directly in
the locations scanned: Application Support, Caches, Preferences and
LaunchAgents in both Library folders; Containers, Group Containers, Logs, Saved
Application State, WebKit and HTTPStorages in yours; LaunchDaemons and
PrivilegedHelperTools in `/Library`; the package receipts; and `bin`, `etc`,
`opt` and `share` in `/usr/local`. One folder further down, only a name with
the app's whole bundle ID in it counts, at every level: "Notes" inside another
app's folder is that app's. Links are listed as links and never followed.

## Settings and files

Settings has two sections, Matching (how far the search for an app's files
goes) and Orphans (whether Claude Code reviews a scan). Those, the window's
form, the widths of the two review panels and the last choice of "Leave a stub
.app" are kept in the preferences domain `io.camb.hermit.appcleaner`. To go back to the defaults, quit it and
run:

```sh
defaults delete io.camb.hermit.appcleaner
```

A failed Claude Code review leaves its report in `~/Library/Logs/AppCleaner`.
Nothing else is written, and no system setting is changed.
