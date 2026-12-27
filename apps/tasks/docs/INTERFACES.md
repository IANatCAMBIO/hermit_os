# Tasks — how the code is put together

The rules and the shape of the code, for anyone changing it.  Headers in
`src/` carry the full detail of every function; this document says how the
pieces fit and the rules they all follow.  What a move to another toolkit
would take is in [docs/PORTING.md](../../../docs/PORTING.md) at the root of
the repository.

---

## 1. Hard rules

1. **Never touch the live data** — not from code, not from a shell, not
   "just to look": `~/Library/Application Support/Hermit OS/` holds what
   the installed apps are using.
2. **Every build, run and test uses the sandbox.**  `make run`, `make seed`,
   `make test`, `make ui-check` set `TASKS_DATA_DIR` to a directory under
   `dev/` (gitignored) and `HERMIT_SHARED_DB` to a database file inside it.
   Never run the binary by hand without BOTH set: a plain launch uses
   `~/Library/Application Support/Hermit OS/tasks/` and the shared database Notes
   uses too (`~/Library/Application Support/Hermit OS/`), which are the
   installed apps' real data.  The rules of the shared database
   (`../../../lib/shared_data/docs/PLAN.md`) apply as well.
3. **All persisted state goes through `task_config`.**  No `NSUserDefaults`,
   no `frameAutosaveName`, no `restorable` windows: they would write outside
   the data directory and escape the sandbox.

---

## 2. Layers and names

```
src/*.c, *.h      the core: plain C + GLib (no GTK, no AppKit, no Foundation)
src/*.m, *.h      the AppKit layer: Objective-C, ARC, written in a C style
tests/unit/*_test.c  core tests (link the core objects only)
tools/seed.c      writes the sandbox test database through the core API
tests/ui/ui_check.m  builds the real windows in-process: snapshots, ownership, memory
```

The Makefile compiles every `src/*.c` as core and every `src/*.m` as UI.  A
`.c` and a `.m` must not share a base name.

| Prefix | Meaning |
|---|---|
| `task_…`, `Task…` types, `TASK_…` | the core (carried names: `Task`, `TaskApp`, …) |
| `task_…_t` | newer core types (`task_row_t`, `task_sel_t`) |
| `tasks_…` | AppKit-layer C functions (`tasks_string`, `tasks_row_text`); `shared_ui_…` / `shared_look_…` / `Shared…` are the module shared with Notes |
| `Tasks…` | Objective-C classes, `NS_ENUM` types and their members |
| `tasks_look_…` | look constants |

**GLib stays in the core this phase** and is removed in a later one.  So:

- Core functions still take and return `gchar *`, `GPtrArray *`, `gboolean`,
  and those returns are freed with `g_free` / the `task_ptr_array_free_*`
  helpers, as their headers say.
- **Do not add GLib usage in new code.**  New C uses `<stdbool.h>`,
  `<stdint.h>`, `malloc`/`free`; Objective-C uses Foundation.  The new core
  modules (`task_paths`, `shared_loop`, `task_pane`, `task_order`, the row
  description in `task_rows`) already follow this; their strings are freed
  with `free`.
- Never use GLib's main loop, timers, idles or threads (`g_timeout_add`,
  `g_idle_add`, `GThread`, `GMainLoop`).  Nothing runs a GLib main loop under
  `NSApplication`; such a timer silently never fires.

### Core modules

| Module | What it is |
|---|---|
| `task_paths` | the data directory for the ini (`$TASKS_DATA_DIR`, else `~/Library/Application Support/Hermit OS/tasks`) |
| `task_config` | the settings: `<data dir>/tasks.ini`, one registry of keys and defaults |
| `task_app` | `TaskApp` (the open database + the event bus) and the outside-change watch |
| `shared_loop` (lib/shared_data) | timers, main-queue hand-back, background work, on libdispatch |
| `task_dates` | local-day arithmetic, due-date formats and parsers, `task_due_urgency` |
| `db` | Tasks' queries over the shared database; the schema, stamps, WAL, path and backups are the shared module's (`shared_db.h`, from `../../lib/shared_data`) |
| `search` | the search box's query language (unchanged) |
| `recur` | recurrence arithmetic, completing an iteration, the reconcile of a Done another writer left |
| `cleanup` | deleting completed tasks once they are older than the retention |
| `task_worker` | the scheduler the recurrence reconcile, the cleanup pass and the notifications are registered with |
| `task_view`, `core_views` | the registry of sidebar views (All Tasks, All Favorites, 3-Day Forecast) |
| `task_ops` | creating a task, the default tags |
| `task_rows` | what a task row SAYS, as toolkit-neutral data |
| `task_pane` | the sidebar selection type; collects a selection's rows + status line |
| `task_sidebar` | the sidebar's selection fallback after a rebuild |
| `task_order` | saved manual and Kanban orders |
| `task_sort` | the list's sort orders |
| `task_board` | the Kanban board's rules |
| `task_edit` | what the editor's fields mean |
| `cal_plan`, `cal_store`, `cal_backend`, `cal_sync` | the calendar sync: the per-task decision, its binding table, the calendar as it sees it, the pass |

---

## 3. Threading

- **Everything is main-thread only** unless its header says otherwise: the
  `TaskApp`, its database connection, `task_config`, `task_dates` (its
  timezone cache), every AppKit object.
- A SQLite connection never crosses threads.  Background work that needs the
  database opens its own with `task_db_open_existing`, as the main
  connection does at launch: nothing in the app creates the file
  (`task_db_open` is the tests' and the seed tool's), so a worker never
  makes an empty database where the user moved the real one aside.  Its
  commits bump `data_version` for the main connection, so they reach the
  windows through the outside-change watch (§4) like any other app's.
- Background C work: `shared_background(fn, ctx)`; it hands its result back
  with `shared_main_async(fn, ctx)`.  It must copy every setting it needs
  BEFORE it starts.
- Objective-C may use GCD and blocks directly: capture
  every input as locals, hop back with
  `dispatch_async(dispatch_get_main_queue(), …)`, guard against stale results
  with a generation counter, and wrap a background block's body in
  `@autoreleasepool`.
- Timers in the core: `shared_timer_once` / `_every` / `_cancel`
  (ids: 0 = none, never reused, cancelling a dead id is a no-op).  UI timing in
  Objective-C uses `dispatch_after` with a superseding id.

---

## 4. Events and refresh

`TaskApp` carries four events (`src/task_app.h`):

| Fire | Meaning | Who fires it |
|---|---|---|
| `task_app_notify_changed` | structure changed: refresh sidebar + task pane + open editors | an outside change, a failed write (`task_app_write_failed`), the cleanup pass, Save +1, a discarded new task, the Reminders panel |
| `task_app_notify_tasks` | tasks changed: task pane, day planner; the sidebar only if the tags changed | editor saves, subtask/attachment edits, Settings changes that alter what rows show, the recurrence reconcile, the calendar sync, a session that began |
| the notes event (`task_app_listen_notes`) | Notes' data changed elsewhere: re-read open editors' "From note" lines | `task_app_check_outside` only |
| `task_app_status(app, fmt, …)` | a one-line message for the status bar | anyone |

**Outside changes.**  The database is shared with Notes (and with scripts).
`task_app_check_outside` calls `shared_db_poll` on the main connection; when
another connection has committed, it fires `task_app_notify_changed` if the
tasks revision moved, else the notes event if the notes revision moved, and
the tasks event if only the shared settings did (the calendar's).  It
runs every second (`task_app_watch_start`) and when the app becomes active.
The main connection's own writes never count: after each of its commits it
polls again and adopts the revisions, unless another connection committed
too, in which case the moved revisions stay pending for the next check.  The refresh keeps selection
and scroll where the same tasks remain; an editor with a pending save saves
it first (only its changed fields) and then reloads.

**Writes name their columns.**  Never write a whole task row back:
`task_db_task_update(db, before, after)` writes only the editable fields in
which `after` differs from `before` (the row as loaded), so another app's
change to a field the user did not touch survives.  The other writers are
single-purpose setters (`task_db_task_set_status`, …).

The library window is the listener.  It drops its four subscriptions FIRST
when it shuts down, before the editors close, because a closing editor's final
save fires the task event.

Inside the library window's own code paths, call its refresh methods directly
(`refresh_tasks`, `refresh_sidebar`, `full_refresh`); from anywhere else
(editor, Settings, core) fire the event.

**Refresh-while-handling hazard.**  A refresh rebuilds views.  If the code
asking for it is running inside a handler of a view the refresh will destroy
(a card's mouse-up, a cell's action), defer it one run-loop pass:
`dispatch_async(dispatch_get_main_queue(), ^{ … })` with a weak window.

---

## 5. The library window and its panes

`src/library_window.h` is the contract.  In short:

**The window owns the shared state; each has one writer.**

| State | Reader | Single writer |
|---|---|---|
| `selection` (`task_sel_t`: view / tag + id) | everyone | `select:` (called by the sidebar and the Favorites bar) |
| `search` (`const TaskSearch *`, NULL = no filter) | everyone | the search field's action |
| `kanban_on` | shell | `toggle_pane` (the `toggle-pane` command) |

Panes read these through the window and never keep copies.

**The window owns the refresh.**  `refresh_tasks` calls
`task_pane_collect(app, selection, search)` — the tasks of the selection,
filtered by the search, completed ones left out when the setting hides them,
described as rows — sets the status bar's location line, and hands the rows to
the visible pane with `show_rows:`.  A pane never queries the database for the
rows it shows.

**The pane protocol** (`TasksTaskPane`, implemented by `TasksTaskList` and
`TasksKanban`):

| Method | Contract |
|---|---|
| `show_rows:` | take OWNERSHIP of the row list (free the old one with `task_row_list_free`); NULL = the pane is being hidden, drop everything.  Apply your saved order; re-read the settings you draw by; keep selection and scroll where the same tasks remain |
| `selected_task_ids` | what every task command acts on, in display order |
| `view_changed` | the sidebar selection moved: drop selection, scroll, "show all completed" |
| `cancel_drag` | abandon a drag in progress |
| `shut_down` | free rows, stop timers, remove observers; idempotent |

**Selection is pane-polymorphic.**  Every task command acts on
`[library selected_task_ids]`, which asks whichever pane is visible.  No
command knows which pane is up.

**Context menu.**  Both panes show the same menu: make the clicked row/card
part of the selection (inside the selection keeps it, outside collapses to it),
then use `[library task_context_menu]`.

**Saved orders** (`src/task_order.h`).  The list uses family
`TASK_CFG_FAMILY_MANUAL`, the board `TASK_CFG_FAMILY_KANBAN`.  **Never save an
order while a search is active** — `[library manual_sort_live]` is the test;
the list refuses the drop, the board skips the order half of a drop (its
status half still runs).  Reading an order is always allowed.

**There are no lists.**  Tags are the only organisation (db.h): a task
carries any number of them, none included, and the schema deletes a tag no
task and no note carries.

**The sidebar** (`src/sidebar.h`) shows the views, the Tags header and every
tag; it reports selection changes with `[library select:]`; `reload`
rebuilds from the database and must leave exactly one row selected (never
the Tags header), moving the selection to the first view if its row has
gone (`task_sidebar_pick`).  It owns Edit Tag (emoji, favorite; never the
name), Clear Tag and the two favorite commands.  **The Favorites bar**
(`src/favorites_bar.h`) shows one button per favorite view or tag and selects
through `[library select:]` too.  The window rebuilds both when the tags change
(`tag_rows`: ids, emojis, favorites), and drops a gone tag's saved orders
(`task_order_drop`).

---

## 6. The row display contract

- `task_rows.h` decides the CONTENT and EMPHASIS of a row: lines, each with a
  glyph `prefix`, `text`, and flags `bold` / `italic` / `strike` / `small` and
  `alpha_pct`.  It decides nothing about fonts or colours.
- `row_text.h` is the ONE renderer: `tasks_row_text(row, emphasized)`
  returns the attributed string; `tasks_row_text_height(text)` measures it.
  A line never wraps: it is cut short with an ellipsis.
- **Neither pane formats row text itself.**  If the look of a row must change,
  change `row_text.m` so both panes change together.
- A title outside the rows (day planner blocks, reminders, the subtask
  editor's parent line) goes through `tasks_title_string(task, untitled)`
  (`ui_util.h`).
- Dimming is alpha on the base colour, never a fixed grey.  Pass
  `emphasized:YES` for a selected row in a key window.
- To update one row in place (the checkbox): re-fetch the task, build a
  `TaskRowCtx` with `task_row_ctx_init(app, &ctx)`,
  `task_row_describe`, replace the row, reload that table row and its height.
- Core text → `NSString`: always `tasks_string()` (`ui_util.h`), never `@()` or
  `stringWithUTF8String:` (they return nil for invalid UTF-8, which a
  hand-edited database can hold).

---

## 7. Commands

One table (`src/commands.m`) of string identifiers drives menu items,
toolbar items and validation.  `tasks_commands_install` gives it to the
shared command module (`shared_commands.h`, the same one Notes uses).

- Items are made with `shared_command_menu_item` (with an optional parameter,
  an `NSNumber`) and `shared_command_toolbar_item`.
- Every command is app scope: its items send `run_app_command:` to the app
  delegate (so they work from any window), which carries out its own and
  hands the rest to the library window's `run_command:`.
- Each owner — app delegate, window, sidebar, task list — has a table of
  `shared_command_handler_t` rows (identifier, run, validate);
  `shared_command_run` finds the row and calls it.
- `validateUserInterfaceItem:` answers through `shared_command_validate`: the
  row's validate function says whether the command can run, and adjusts the
  title, icon and check mark in the `SharedCommandState` it is given.
- **A toggling command names what a click will DO** ("Hide Completed" while
  they are shown; the toolbar icon likewise).  No check marks, except the
  column-visibility items.
- A menu item carrying a parameter keeps the title it was built with.
- The Edit menu's Undo / Redo / Cut / Copy / Paste / Delete / Select All are
  NOT commands: standard selectors, nil target, so text fields get them.

| Command | Owner | Shortcut | Param |
|---|---|---|---|
| About, Settings…, Tasks Help | app | –, ⌘, , ⌘? | |
| New Task | shell | ⌘N | |
| Quick Task | shell | ⌃⌥⌘T (also system-wide, `shared_hotkey.h`) | |
| Delete Task | shell | ⌘⌫ | |
| Info… (open editor) | shell | ⌘I | |
| Clear Completed Tasks | shell | | |
| Find… | shell | ⌘F | |
| Hide/Show Completed | shell | | |
| Hide/Show Subtasks | shell | | |
| Hide/Show Sidebar | shell | ⌃⌘S | |
| Hide/Show Favorites Bar | shell | | |
| Hide/Show Day Planner | shell | ⇧⌘D | |
| Compact/Full Controls | shell | | |
| Kanban/List View | shell | ⇧⌘K | |
| Mark Complete/Incomplete | shell | | BOOL |
| Set/Clear High Priority | shell | | BOOL |
| Add Tag ▸ (every tag) | shell | | tag id |
| Edit Tag… | sidebar | | tag id (none: the selected tag) |
| Add to / Remove from Favorites | sidebar | | |
| Clear Tag from All Tasks | sidebar | | |
| Done / Tags / Status / Due Date / Scheduled / Completion Date / Creation Date columns | task list | | |

**Which tags a new task gets.**  `task_ops_task_create` gives every new task
the default tags (`TASK_CFG_DEFAULT_TAGS`, NAMES, one per line, chosen in
Settings: a tag exists only while a task or a note carries it, so a default
may name one that has gone, and creating the task makes it again).  New Task
adds `task_sel_new_task_tag(app, selection)` (`task_pane.h`): the selected
tag, none for a view.  Save +1 gives the saved task's tags instead
(`task_ops_task_create_like`).  Quick Task gives the default tags alone,
and opens the editor in the lower-right corner of `NSScreen.mainScreen`
(`tasks_editor_open_new(…, true)`); `shared_hotkey.m` registers its shortcut
system-wide through Carbon while `TASK_CFG_QUICK_TASK_HOTKEY` is on.

A bare key is never destructive: Delete is ⌘⌫ through the menu, not a
`keyDown:` case.  Delete Task is disabled while any text is being edited (the
key window's first responder is an `NSText`), because ⌘⌫ is also "delete to
the start of the line" there; a disabled item lets the key through.  To add a
command: one table row and one row in its owner's handler table, with a
validate function if its state varies.

---

## 8. Config, look, utilities

**Config** (`src/task_config.h`): every fixed key has a `TASK_CFG_*` name and
its default lives in the registry in `task_config.c` — call sites never pass a
default.  Read with `task_config_get` / `_get_bool` / `_get_int`, write with
`task_config_set` / `_set_bool` / `_set_int` (written through at once).
Adding a key = one `#define` + one registry row if it has a default.

**Look** (`src/look.h`): every size, timing and non-system colour.  Use
semantic system colours where one fits; otherwise `tasks_color(TasksColor…)`,
which adapts to light/dark by itself.  The dark values were chosen for this
port (GTK had light values only) and are open to the owner's taste.  Add a
constant there rather than a literal in your file.

**Utilities** (`src/ui_util.h`): `tasks_string`, `tasks_title_string`,
`tasks_tag_title`, `tasks_popup_button`, `tasks_app_icon` — this app's own.
Everything both apps share is in `../../lib/shared_ui/src` (`shared_ui.h`,
`shared_tool_panel.h`, `shared_look.h`), compiled in from
`SHARED_UI_DIR`: `shared_ui_symbol`, `shared_ui_image_view`,
`shared_ui_notice`, `shared_ui_confirm`, `shared_ui_pick_path`,
`shared_ui_place_lower_right`, `shared_ui_emoji_field`, the status
labels, `SharedTable`, `SharedSplitController`.  Every dialog takes a
completion block and the call returns at once.  **No system alerts and no
sheets** (owner decision, 2026-10-16, as Notes): a notice, a question or a
small form is a tool panel (`SharedToolPanel`) — a floating utility
window with a centred symbol-and-headline header — never `NSAlert`, an alert sheet, a
custom sheet or `runModal`.  `shared_ui_notice` and `shared_ui_confirm`
are built on it; Edit Tag and the date pickers build their own with
`panel_with_title:…`, whose handler returns a problem to keep the panel
open.  In a tool panel Escape and the close box are no answer (Cancel),
never the default button, and a destructive button is never the default.
The file chooser is the system's (`shared_ui_pick_path`, app-modal).
Every table is a `SharedTable` (or a subclass of it), which selects a
clicked row on mouse-down and opens the selection on Return.

**Focus rings**: `NSFocusRingTypeNone` on toolbar text fields ONLY (the search
field has it).  Every other field keeps the system ring: use a stock bezeled
`NSTextField` and do not set `focusRingType`.

---

## 9. Ownership and memory conventions

Files has a footprint problem traced to one pattern (rule 9.6), and its
singletons never remove their observers.  Do not copy Files code on trust:
read it for the problems below first.

### 9.1 Who retains windows

| Object | Owner | Released when |
|---|---|---|
| `TaskApp` | app delegate | `applicationWillTerminate:`, after the window shut down |
| `TasksLibraryWindow` | app delegate (`library`) | quit |
| panes (sidebar, list, board) | the library window (strong properties) | with it |
| editor controllers | the editor module's registry, keyed by task id | `windowWillClose:` removes the entry |
| Settings controller | one module-level `static` | `windowWillClose:` sets it to nil |
| tool panels | `shared_tool_panel.m`'s set of live panels | `windowWillClose:` |

`NSWindow.windowController` and `NSWindow.delegate` do not retain.  A window
controller nobody owns is freed under its window: put it in a registry or a
static and take it out in `windowWillClose:` — as the LAST statement, since
nothing else may be keeping `self` alive.

### 9.2 Back references are weak

Panes hold the library window `weak`.  Views hold their controller `weak`.
Targets and delegates are weak by AppKit's design; keep them so.

### 9.3 Blocks

A block that is stored or runs later (`dispatch_after`, completion handlers
kept in a property, observers) captures `self` weakly and re-checks:

```objc
__weak TasksLibraryWindow *ws = self;
dispatch_after(…, dispatch_get_main_queue(), ^{
    TasksLibraryWindow *s = ws;
    if (!s || s.is_shut_down) return;   /* gone, or closed */
    …
});
```

A `shared_ui_*` completion block is released when the dialog ends, so it cannot
form a cycle — but the window may have shut down meanwhile: check
`is_shut_down` (or equivalent) before acting.

### 9.4 Observers, timers, C callbacks

- Notification observers added by a per-window object are removed in its
  `shut_down`.  Block observers: keep the token, remove it, nil it.
- An `NSTimer` retains its target; a repeating one must be invalidated in
  `shut_down`.  Prefer `dispatch_after` with a superseding id.
- A `shared_loop` timer or `task_app_listen_*` subscription given
  `(__bridge void *)self` holds an UNRETAINED pointer.  Cancel / unlisten in
  `shut_down`, before the object can go away (the library window does both).
- `dealloc` is not teardown.  Every window-scoped object has an idempotent
  `shut_down`, called from `windowWillClose:`.  `dealloc` frees only what the
  object alone owns (a pane's row list); it must not write config, close
  windows or touch the `TaskApp`, which may already be gone.  The library
  window's `dealloc` asserts that `shut_down` ran.

### 9.5 C memory in Objective-C objects

A `task_row_list_t *` (or any core allocation) held by a view is freed when
replaced, in `shut_down`, and in `dealloc`.  Core strings: `g_free` for
`gchar *` returns, `free` for the new plain-C modules — the header says which.
CF objects from a `Create`/`Copy` call are released by hand or bridged with
`CFBridgingRelease`.

### 9.6 Images — the Files footprint bug

An `NSImageView` created with a zero frame (`-init`, `+imageViewWithImage:`),
sized only by Auto Layout, and given its image before any layout pass has no
target size: AppKit renders the image's LARGEST representation (1024 × 1024 px
= 4 MB for a system icon), caches it, and the layer keeps a second copy.  A
table of such cells cost Files 86–127 MB instead of 11.

- **Every image view is made with `shared_ui_image_view(image, width, height)`**
  (`shared_ui.h`): framed first, image set last, size constraints included.
  Never `[[NSImageView alloc] init]` or `imageViewWithImage:`.
- **Command icons are SF Symbols from `shared_ui_symbol(name, size)`**.  Use it
  for buttons, toolbar items and menu items too; never `imageNamed:` for them.
  The one bundled picture, the app's icon, comes from `tasks_app_icon(size)`.
- A file's icon (attachments): `[NSWorkspace iconForFile:]` handed to
  `shared_ui_image_view` at the row's icon size — never to a zero-frame view.
- No unbounded caches: bound with `NSCache.countLimit` or by construction.

### 9.7 How to check

```sh
make ui-check          # in-process: ownership is exact, heap budget, 4 MB regions
```

`tests/ui/ui_check.m` opens and closes the real windows repeatedly and checks
that closed windows are RELEASED (weak references go nil), no listener stays
subscribed, the heap stays within a budget, and no 4 MB region exists outside
the allocator's arenas.  **Extend it when you add a window or a view that owns
something.**  Its heap budget is loose because AppKit itself grows the heap
(its header comment has the measurements); the ownership checks are the exact
ones.

With Developer Tools access (the tools below hang without it, as they did in
the foundation session), also run:

```sh
make seed && make run &                       # then use the UI: open/close windows
leaks <pid>                                   # expect "0 leaks"
footprint <pid>                               # before and after exercising the UI
vmmap <pid> | grep -E '\[ *(4112|4096)K'      # ignore MALLOC_TINY / MALLOC_SMALL lines
TASKS_DATA_DIR="$PWD/dev/data" HERMIT_SHARED_DB="$PWD/dev/data/shared_data.db" leaks --atExit -- \
    build/ui_check.app/Contents/MacOS/ui_check "$PWD/dev/snapshots"
```

Anonymous (`VM_ALLOCATE`), `CG image` or `CoreAnimation` regions of 4096K /
4112K mean rule 9.6 has been broken.  `MALLOC_SMALL` and `MALLOC_TINY` regions
are 4 MB by design on macOS 26 and mean nothing.  `ui_check <dir> <seconds>`
stays alive that long so these tools can be pointed at it.

---

## 10. Adding to it

- New pure logic → a core `.c/.h` pair + a `tests/unit/<name>_test.c` (use
  `tests/check.h`, `tests/fixture.h`).
- Before writing a helper, look in `ui_util.h`, `look.h`, `task_*.h` and
  `lib/shared_ui/src`.  If the one there does not fit, extend it.

---

## 11. Compact mode — the specification

Entering Compact (`TASK_CFG_COMPACT` → 1):
1. Save the current window size as `compact_pre_w` / `compact_pre_h`.
2. Hide the toolbar and the Favorites bar; show the sidebar only if
   `compact_sidebar` (default 0) says so — Compact remembers its own sidebar
   choice, as it remembers its own window size, and Hide / Show Sidebar writes
   that key while Compact.
3. Show the floating controls: Show / Hide Sidebar, New Task and Delete
   Task as a three-button plate, `tasks_look_float_margin` from the
   bottom-right of the task pane.
3a. Show the list columns Compact remembers (`compact_col_*_visible`, by
   default ✓, Task, Tags and Due Date); the header menu writes those keys
   while Compact.  Leaving Compact shows the full mode's `col_*_visible`.
4. Clear an active search (the field that would clear it is now hidden),
   through the same path as the user clearing it.
5. Resize the window to `compact_w` × `compact_h` (default 600 × 500).

Leaving Compact:
1. Save the current window size as `compact_w` / `compact_h`.
2. Show the toolbar; hide the floating controls.
3. SHOW the sidebar and the Favorites bar, and record `sidebar_visible = 1`
   and `favorites_bar_visible = 1`.
4. Resize to `compact_pre_w` × `compact_pre_h` (default 980 × 640).

Launch in Compact uses `compact_w` / `compact_h`; closing in Compact also
saves the size to them.  One applier sets all of it and titles the command
("Compact Controls" / "Full Controls").  In AppKit the resize is a plain
`setFrame:display:animate:` keeping the top-left corner.

In full mode the sidebar's saved visibility is restored at launch
(`sidebar_visible`, default shown).

---

## 12. Mac conventions

- Menus: App, File, Edit, View, Window, Help.  About / Settings / Quit are in
  the App menu, not File.
- Shortcuts as in §7.  ⌘W closes the key window; closing the library window
  quits (editors are flushed first).
- Window titles: the library window is "Tasks — <view or tag>"; an editor's
  is its task's title ("Untitled Task" without one); Settings' is the section
  shown.
- Dialog buttons are named for their action ("Delete", "Create"), with
  Cancel; destructive ones use `shared_ui_confirm(…, destructive:YES)`.
  In a confirm Cancel is the default button (Return), as in Notes: a key
  press never performs the action (owner decision, 2026-10-16).
- No system alerts (owner decision, 2026-10-13): every message or question
  is a tool panel (§8).
- No custom tooltips, double-click timers or classic-scrollbar forcing: the
  system's own behaviour is the right one.

---

## 13. Style (the owner's rules; reviewers check them)

- snake_case for our own variables, functions, methods, properties, files.
  AppKit overrides and delegate methods keep Apple's names.  Classes and
  `NS_ENUM`s are PascalCase with the `Tasks` prefix.
- K&R braces; a function or method DEFINITION has its return type on its own
  line and its opening brace on its own line.
- Every function and method has a comment block: purpose, `Inputs:`,
  `Output:` with the error convention.  The full block is in the header for
  public API; the definition repeats a one-line summary and points there.
  Comments say WHY.  A changed behaviour is not finished until its comment is.
- `/* */` comments only.  Section rules like
  `/* ── Commands ───── */`, never `#pragma mark`.
- No dead code, no commented-out code, no unused functions, no "just in
  case".  When something is replaced, the old path goes in the same commit.
- One definition of every constant, struct and helper.
- One module per `.h`/`.m` pair, flat `src/`.  ARC.  No nibs, xibs or
  storyboards.  No categories.  `TasksTaskPane` is the one protocol.
- Zero warnings from `make`.

---

## 14. Verification before you hand back

```sh
make clean && make      # zero warnings
make test               # release checks: build, core, UI
make seed               # fresh sandbox database (45 tasks, a dozen tags; 3 Notes items)
make ui-check           # snapshots in dev/snapshots, ownership + memory checks
make run                # the app, against dev/data
```

`make ui-check` writes PNGs of each window (light, dark, list, board, editor,
Settings) with no screen-recording permission: look at them.

---

## 15. Decisions worth knowing

- **GLib stays in the core for now.**  New code uses plain C types.
- **`TaskApp` holds no window handle and no editor registry**: the AppKit
  layer owns its windows (§9.1).  Listeners carry the window as context and
  are removed before it goes.
- **Shared databases only.**  The file Notes and Tasks share carries
  `application_id` and `user_version` stamps (`shared_db.h`); any other
  file is refused untouched.
- **The database is Hermit OS Database Manager's.**  `hermit_db.app`
  (`../hermit_db`) creates the file at `shared_db_path()`, checks it and
  backs it up.  Tasks opens it with `task_db_open_existing` and, when it is
  missing or will not open, shows one notice naming the Database Manager
  and quits.
