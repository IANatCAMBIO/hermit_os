# Building Shepherd

The goals every Hermit OS app has (building, signing, `install`, `clean`,
`test-build`) come from `lib/make/app.mk`, whose first comment lists what an
app's Makefile can set; this app's own Makefile holds the rest.

## Toolchain

- **Compiler**: clang (ships with Xcode Command Line Tools)
- **Languages**: Objective-C with ARC, and C11
- **Platform**: macOS 14+

## Dependencies

No external libraries: Cocoa and UniformTypeIdentifiers, and `lib/shared_ui`
from this repository. Tools it runs, all but the last part of macOS:

| Tool | Used for |
|------|----------|
| `tar` | making, checking and unpacking backups |
| `mdfind` | finding instructions files through Spotlight |
| `sips`, `iconutil`, `plutil`, `codesign` | building and signing the bundle |
| `claude` | started in a Terminal window to open a session |

## Build

```sh
make          # builds Shepherd.app
make run      # builds and opens it
make install  # to $(INSTALL_DIR) (default ~/Applications); restarts a running copy
make clean    # removes Shepherd.app and build/
```

## Tests

None of the test targets is a dependency of `all`, `run` or `install`.

```sh
make test           # all of the below
make test-build     # clean rebuild with no warnings, plutil -lint, codesign --verify
make test-unit      # transcripts, each day's tokens and time and their file, instances, sessions, context files, the Terminal script
make test-features  # backing up, both restores, archives to refuse, rollback, clean-up
make test-ui        # the windows, built in-process; snapshots in dev/snapshots
```

Each test program gets a scratch home folder under `dev/test` with a made-up
`~/.claude`, and stops if it is given any other: no test reads or writes the
real one. Opening a Terminal window, showing a tab and quitting an instance
are tried by hand.

## Source layout

```
src/
  What it reads and does, without an interface:
  processes.c/h        Claude Code's processes: start time, terminal
  claude_paths         where Claude Code keeps things; reading its JSON
  transcript_lines     follows a transcript as it grows
  transcript_reader    one session's: tokens, activity
  work_time            how long something was worked on, from the moments it was written about
  day_tokens           the tokens used and time worked each day, over every transcript, and the file they are kept in
  instances            the running instances, from ~/.claude/sessions
  session_history      every session kept, and moving one to another folder
  context_files        finding, reading and saving context files
  backup               archives: making, checking, restoring; clean-up
  terminal             opening Claude Code in Terminal, showing a tab

  The app, on lib/shared_ui:
  main.m, app_delegate launch, menus, and the table of commands
  identity.h, look.h   names; sizes and timings
  app_prefs            the user defaults
  main_window          the window, its commands and their questions
  menu_bar_item        the menu bar's count or icon, on shared_menu_bar_item
  usage_monitor        counts the tokens when macOS says a transcript changed (FSEvents), for the menu bar and the window
  usage_chart          the graph of the tokens used each day
  panes                the five lists, each a shared_list_pane
  context_editor       the editor under the context files
  settings_window      Settings
resources/
  Info.plist           bundle metadata (version and build date stamped by make)
  app_icon.png         the app icon, 1024 px
tests/
  check.h                      the scratch home folder
  unit/transcript_test.m       test-unit
  features/backup_test.m       test-features
  ui/ui_check.m                test-ui
VERSION                the bundle version; edit it to change it
```
