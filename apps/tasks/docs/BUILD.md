# Tasks — Build Guide

The goals every Hermit OS app has (building, signing, `install`, `clean`,
`test-build`) come from `lib/make/app.mk`, whose first comment lists what an
app's Makefile can set; this app's own Makefile holds the rest.

## Toolchain

| Tool | Version |
|------|---------|
| macOS | 14.0 or later (developed on macOS 26) |
| Compiler | Apple clang from the Xcode Command Line Tools (developed with clang 21) |
| make | the system `make` |
| pkg-config | MacPorts `pkgconf` |

No Xcode project is used.  The Command Line Tools are enough:

```sh
xcode-select --install
```

## Dependencies

| Library | Used for | Where it comes from |
|---|---|---|
| Cocoa, UniformTypeIdentifiers | the interface | macOS SDK |
| Carbon (`RegisterEventHotKey` only) | Quick Task's system-wide shortcut, ⌃⌥⌘T (`shared_ui/src/shared_hotkey.m`); needs no Accessibility permission | macOS SDK |
| libdispatch, CoreFoundation | timers and background work in the core; the tests' run loop | macOS SDK |
| GLib 2 (`glib-2.0`; developed with 2.88) | utilities in the core — strings, arrays, key file, dates | MacPorts `glib2` |
| SQLite 3 (3.35 or later; developed with 3.54) | storage | MacPorts `sqlite3` |
| `shared_db` (the shared database module: schema, stamps, path, backups, check) | the database Notes and Tasks share | `lib/shared_data` in this repository, compiled in from source (below) |
| `shared_ui` (the shared interface module: the command table and its dispatch, the tool panel, the sidebar's split view, the table, status labels, the emoji slot, `shared_look.h`) | what Notes and Tasks show the same way | `lib/shared_ui` in this repository, compiled in from source (below) |
| UserNotifications | reminders through Notification Center, when Settings chooses it (`lib/shared_ui`’s `shared_notice`) | macOS SDK |
| EventKit | the day planner's calendar: the macOS Calendar's events, and the sessions written to it (`src/cal_eventkit.m`, `shared_ui/src/shared_calendar.m`); asks for calendar access once, the reason in `Info.plist` (`NSCalendarsFullAccessUsageDescription`) | macOS SDK |

```sh
sudo port install glib2 sqlite3 pkgconf
```

GLib is used by the core, and by the interface only where it calls the
core, and is to be removed.  GTK, GDK, Pango and
GIO are not used or linked.  After
installing or upgrading a port, run `make clean && make`.

MacPorts installs `pkg-config` in `/opt/local/bin`; the Makefile finds it
there when it is not on `PATH`.

### The shared database module

The files of `shared_data/src` are compiled into the core with this
project's flags (`build/shared_db.o` and the others, linked into the app, the
tests, the seed tool and ui-check), and `shared_data/src` is on the include
path.  The Makefile takes it from

```make
SHARED_DATA_DIR ?= $(HERMIT_ROOT)/lib/shared_data
```

which is its folder in this repository; `make
SHARED_DATA_DIR=/path/to/shared_data` builds against another copy.  The build stops with a message when
`shared_db.c` is not there.  The module is plain C11 and SQLite, the same
MacPorts SQLite this app links.

### The shared interface module

`shared_ui/src/*.m` are compiled into the app with this project's
Objective-C flags (each becomes a `build/*.o` beside the app's own, linked
into the app and ui-check), and `shared_ui/src` is on the include path.
The Makefile takes them from

```make
SHARED_UI_DIR ?= $(HERMIT_ROOT)/lib/shared_ui
```

and stops with a message when the directory has no sources.  The module
is Objective-C against Cocoa only (`shared_ui/README.md`).

Notes, Tasks, Browser, Files, Vault, Audit and the Database Manager must be built
from the same `shared_data`: the module brings an older database file up to its
own schema version (`SHARED_DB_SCHEMA_VERSION` in `shared_db.h`) the first time
an app opens it, after a verified backup, and an app built against an older
module then refuses the file.  `make install` at the repository's root
installs them together.  A sandbox file too old to be brought up is
replaced with `make seed`.

## Targets

| Target | What it does |
|--------|--------------|
| `make` | Build `Tasks.app` in the source directory |
| `make run` | Build, then run the app against the sandbox data in `dev/data` (seeding it first if empty) |
| `make seed` | Recreate the sandbox test database: 45 tasks with a dozen tags (emojis, two favorites), three of them Notes action items (two in notes with a tag of their own) |
| `make test` | The release checks: `test-build`, `test-unit`, `test-ui`. Never part of `make`, `run` or `install` |
| `make test-build` | From-scratch build with zero warnings; valid `Info.plist`, executable and signature |
| `make test-unit` | Build and run the core tests (`tests/unit/*_test.c`); no window is opened |
| `make test-ui` | Same as `make ui-check` |
| `make ui-check` | Build the real windows in-process against the sandbox: writes PNG snapshots to `dev/snapshots` and checks window ownership and memory |
| `make install` | Copy the bundle to `~/Applications` (a running copy is sent SIGTERM, killed after 5 s, and reopened) |
| `make clean` | Remove `build/` and the bundle |

`make run`, `make seed`, `make test` and `make ui-check` always set
`TASKS_DATA_DIR` to a folder under `dev/` and `HERMIT_SHARED_DB` to a
database file inside it (`dev/data/shared_data.db`; each test its own
scratch file under `dev/test-data`), so no development run uses the
per-user data folder or the per-user shared database.  The sandbox
database is created by the seed tool and the tests themselves
(`task_db_open`); the app only opens an existing file.  `dev/` is
gitignored.

The build must produce no compiler warnings.

## Output

```
Tasks.app/
└── Contents/
    ├── Info.plist      resources/Info.plist + identity, version, build date
    ├── MacOS/Tasks
    └── Resources/      app_icon.icns (the app's icon), help.html, chime.wav (the reminder chime)
build/                  objects, app_icon.icns, dependency files, test binaries, seed, ui_check.app
dev/                    sandbox data, test scratch folders, snapshots
```

## Identity and version

The app's name, bundle name, bundle identifier and data-folder name are
defined once, in `src/identity.h`.  The code includes it, and the Makefile
reads it to name the bundle and stamp `Info.plist`.  To rename the app,
change them there and run `make clean && make`.

The version is the one line in `VERSION`.  The build time is written to
`Info.plist` as `HermitBuildDate` and shown in the About panel.

## Compiler flags

`-O2 -Wall -Wextra -Werror=unguarded-availability -mmacosx-version-min=14.0
-MMD -MP`, plus `-std=c11` for C and `-fobjc-arc -Wno-unused-parameter` for
Objective-C (the unused parameters are the ones AppKit's callback signatures
require).  `-MMD -MP` writes header-dependency files, so editing a header
rebuilds what includes it; objects also depend on the `Makefile`, so a flag
change rebuilds everything.

## Code signing

The bundle is signed with the first "Apple Development" identity in the
keychain, or ad hoc (`-`) when there is none.  Override with:

```sh
make CODESIGN_IDENTITY="…"     # list: security find-identity -v -p codesigning
```

A stable identity matters because macOS ties privacy grants to the signature:
an ad-hoc signature changes with every build.  No hardened runtime, no
entitlements, no notarisation — this is a locally built app.

## Tests

```sh
make test
```

The programs, all linked against the core only (no AppKit), include:

| Program | Covers |
|---|---|
| `core_test` | search, recurrence arithmetic (the calendar step, the next occurrence after a completed iteration), opening the shared database and refusing an old v14 file (GLib `g_test`) |
| `config_test` | the data-folder policy and override, config defaults and write-through |
| `shared_test` | the shared database: the column-diff update (two connections change different fields and both survive) and its stamping rules; Notes action items (the Action Items tag the schema gives them, the note lookup, the tombstone, the purge Tasks refuses); the tags Notes shares (a note's tag offered but not shown until a task carries it, its spelling kept, the favorite flags apart, the tag outliving a task while a note carries it); refreshing only on a change to Tasks' data (`change_rev`), never on its own writes; writes failing, and then succeeding, while a second process (this test re-run with `--hold`) holds the write lock past the busy timeout — this test takes about 20 s |
| `cleanup_test` | the completed-task cleanup: the retention policy and its clamp, the calendar cutoff (a month is a month, a clock change allowed for), what a pass takes and what it must not (open work, a completed subtask of an open task, a task between occurrences of a repeat), a tag going with the last task that carried it, and the Notes action item — tombstoned with its link so Notes keeps the note's text, removed outright only once Notes has let go |
| `rows_test` | the row description (lines, emphasis, the tags line, a Notes item's plain title) and the pane collection (filters, search, status line, the Favorites view); which tag New Task gives beside the default tags (the selected tag; none for a view) |
| `tags_test` | tags: adding by name (any case, trimmed), the refusals, a subtask's inherited tags, removal (the last tag too), a tag going with its last task, emoji and favorite, a tag's view and its saved order, the default tags, Save +1's tags |
| `sidebar_test` | a tag's label, the selection fallback after a rebuild, the Favorites bar's button ids |
| `order_test` | saved orders: key spelling, the permutation, dropping keys |
| `sort_test` | the list's sort: the column comparators, the stable multi-key sort, its saved spelling, the block move of a manual drag |
| `board_test` | the Kanban board: dealing rows into lanes, the saved order, the Done lane's order and cap, the insertion slot, the drop itself |
| `edit_test` | the editor's fields: typed dates, times and counts, and the schedule controls as a recurrence |
| `registry_test` | every settings key: its default, a round trip through the file, values edited by hand |
| `app_test` | the event bus, the outside-change watch (`data_version`), due-date urgency, completing a repeating task's iteration (never Done, logged, the due date moved on, the Recurring tag), and the reconcile of a Done another writer left |
| `cal_test` | the calendar sync against a fake calendar (the macOS Calendar is never touched): every planning rule, the binding table (dirty check, compare-and-set reschedule), whole passes — a session pushed, moved, adopted from the calendar, unscheduled by a deletion there, moved to another calendar, removed — and a Google-sync binding found again by its Google id |

They work in scratch folders under `dev/test-data` and refuse to run unless
`TASKS_DATA_DIR` names the sandbox and `HERMIT_SHARED_DB` a file inside it
(`tests/check.h`).  The harness itself (`check`, the exit status, running the main loop) is
`lib/test/test_check.h`, which every Hermit OS app's tests share.

`make ui-check` is the interface's check; see [INTERFACES.md](INTERFACES.md) §9.7.

## Source layout

```
src/
  task_paths.[ch]      data folder
  task_config.[ch]     settings (tasks.ini) and the registry of keys
  task_app.[ch]        TaskApp: the database handle, the event bus, the outside-change watch
  task_dates.[ch]      date helpers
  identity.h           the app's names, once
  db.[ch]              Tasks' queries over the shared database (shared_db.h opens it)
  search.[ch]          search query language
  recur.[ch]           recurring tasks: completing an iteration, the reconcile
  cleanup.[ch]         deleting completed tasks once they are older than the retention
  task_worker.[ch]     scheduler for the recurrence reconcile, the cleanup pass and the notifications

  task_view.[ch]       registry of sidebar views
  core_views.[ch]      the three built-in views
  task_ops.[ch]        creating a task, the default tags
  task_rows.[ch]       toolkit-neutral description of a task row
  task_pane.[ch]       sidebar selection type (a view or a tag); collects its rows
  task_sidebar.[ch]    the sidebar's selection fallback
  task_order.[ch]      saved manual / Kanban orders
  task_sort.[ch]       the list's sort orders
  task_board.[ch]      the Kanban board's rules: lanes, drops, the Done lane
  task_edit.[ch]       what the editor reads from its fields: dates, times, lengths
  cal_plan.[ch]        the calendar sync's per-task decision
  cal_store.[ch]       the calendar sync's table: a session's binding to its event
  cal_backend.h        the calendar as the sync sees it (EventKit, or a test's fake)
  cal_sync.[ch]        the calendar sync: kick, pass on the main thread

  main.m               entry point
  app_delegate.[hm]    launch, menu bar, About, quit
  library_window.[hm]  main window: shared state, refresh, commands
  commands.[hm]        the command table; items, dispatch and validation are
                       shared_commands.h, the handlers sit with their owners
  look.[hm]            sizes, timings, colours
  ui_util.[hm]         core text to NSString, task and tag titles, pop-up buttons,
                       the app's icon
  cal_eventkit.[hm]    the calendar sync's EventKit backend, the shared calendar
                       settings, the watch on the calendar's changes
  task_notify.[hm]     the reminders: which tasks are due, and when to say so
  notify_window.[hm]   the reminder window
  row_text.[hm]        the renderer of a task row's text
  sidebar.[hm]         sidebar: the views and every tag, Edit Tag
  favorites_bar.[hm]   what the Favorites bar shows and does (the bar:
                       shared_favorites.h)
  task_list.[hm]       task list
  kanban.[hm]          Kanban board
  day_planner.[hm]     the day planner's Tasks side: the day's sessions and
                       events, drops, moves (the panel: shared_day_planner.h)
  tag_field.[hm]       the field tags are typed into, with its list of matches
  editor_window.[hm]   task editor
  settings_window.[hm] Settings
tests/
  check.h, fixture.h   the harness the tests share
  unit/*_test.c        core tests (make test-unit)
  ui/ui_check.m        in-process window snapshots and ownership/memory checks (make ui-check)
tools/
  seed.c               writes the sandbox test database
resources/             exactly what the bundle ships, plus the Info.plist template:
  Info.plist           the template; the Makefile stamps identity, version, build date
  app_icon.png         the app's icon, 1024 px; lib/make/app_icon.mk packs it into
                       build/app_icon.icns.  Command icons are SF Symbols
  help.html            Help > Tasks Help
  chime.wav            the reminder chime (see Credits)
docs/
  images/screenshot.png   the README's screenshot
  USER_GUIDE.md, BUILD.md, INTERFACES.md
```

Every `src/*.c` is compiled as core and every `src/*.m` as interface, so a
file left in `src/` is built: delete what is no longer used.

## Credits

`resources/chime.wav`, the reminder chime, is "Data Select Safely" from
tunetank.com (the file was `tunetank.com_data-select-safely.wav`).

## Platform notes

- **macOS only.**  What moving to another toolkit would take is in
  [docs/PORTING.md](../../../docs/PORTING.md) at the root of the repository.
- **The app runs on the macOS it was built on, or later — not yet on 14.**
  The sources are compiled for macOS 14.0 and use no newer API, but the
  binary is linked for the build machine's macOS (`LINK_MACOS` in the
  Makefile, also written to `LSMinimumSystemVersion`), because the MacPorts
  GLib and SQLite libraries are built for the system they were installed on.
  The app also loads those two libraries from `/opt/local/lib`, so it runs
  only on a Mac with those ports installed.  Both limits go when GLib is
  removed and the system SQLite is used.
- clang cannot check availability for messages to `NSApp`
  (a `__kindof` receiver); review those by hand.  `[NSApp activate]` needs
  macOS 14, which is why the deployment target is 14.0.
- The date helpers and the tests assume the local time zone is resolvable.
- `leaks`, `vmmap`, `footprint` and a debugger need Developer Tools access
  (`DevToolsSecurity -status`); without it they wait for an authorisation
  prompt.  `make ui-check` needs none.
