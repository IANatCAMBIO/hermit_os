# Notes — how the code is put together

The rules and the shape of the code, for anyone changing it: hard rules,
the hooks between the core and the windows, commands and the keyboard map,
threading, the byte-offset rule, memory and ownership, test data.  What a
move to another toolkit would take is in
[docs/PORTING.md](../../../docs/PORTING.md) at the root of the repository.

**Tags, not folders** (`../../../lib/shared_data/docs/PLAN_TAGS.md`).  Notes
live in one store, organised by tags shared with Tasks.  A note's tags are
the #tags of its text, kept on its TAG LINE — block 0, an `ON_BLOCK_TAGS`
block, the title after it (`BLOCK_MODEL.md`).  Tags given from outside it —
a drop on a tag — are appended to the tag line as #words,
`on_note_append_tags` in `action_sync.h`.  New Note's note is
`on_note_new_from_text(db, NULL, "\n")`: an empty tag line, a title line, an
empty body line, never a tag, whatever is selected.

Contents: 1 hard rules · 2 layout of the tree · 3 the core and its hooks ·
4 how the UI modules fit together · 5 adding to it · 6 commands and the
keyboard map · 7 threading · 8 the byte-offset rule · 9 memory and
ownership · 10 data and test data · 11 code style · 12 verification ·
13 decisions worth knowing · 14 known hazards.

---------------------------------------------------------------------------

## 1. Hard rules

1. **Never touch the owner's live data — not even to read it.**  Off
   limits: `~/Library/Application Support/Hermit OS/`,
   `~/Library/Mobile Documents/com~apple~CloudDocs/Notes/`,
   `~/.local/share/notes/`, `~/.config/notes/`, `~/.cache/notes-*.sock`.
2. **Every run uses test data.**  `make run`, `make seed`, `make test` set
   `NOTES_DATA_DIR` to a folder under `dev/` and `HERMIT_SHARED_DB` to a
   database file inside it.  If you start the app by hand, set both:
   `NOTES_DATA_DIR=$PWD/dev/data HERMIT_SHARED_DB=$PWD/dev/data/shared_data.db Notes.app/Contents/MacOS/Notes`
   (its log's first `[launch]` line names the database it opened — look
   at it).  Without them this build uses the real per-user files: its
   settings in `~/Library/Application Support/Hermit OS/notes/` and the database it
   shares with Tasks in `~/Library/Application Support/Hermit OS/` — the
   owner's live data (`../../../lib/shared_data/docs/PLAN.md`, hard rules).
3. **Change `document.c`, `bnbf.c` and `db.c` with care**: the document
   model is the single mutation path of a note (`BLOCK_MODEL.md`), and
   existing notes must read back byte for byte.
4. **The core API's behaviour is pinned** by `tests/unit/core_api_test.c`
   (what the removed command-line tool's golden suite used to cover); it
   must stay green.
5. **No new GLib** in new code.  GLib stays in the carried core for this
   phase and is removed later.  Objective-C and new C use Foundation and
   plain C; you will still *call* GLib-typed core functions (`gchar *`,
   `GList *`, `g_free`) — that is fine, adding GLib containers or main-loop
   calls to UI code is not.  **Nothing pumps a GLib main loop**: `g_idle_add`,
   `g_timeout_add`, `g_thread` hand-backs never fire.  Use `shared_loop.h` (lib/shared_data).
6. Push only when asked, and only as IANatCAMBIO.

---------------------------------------------------------------------------

## 2. Layout of the tree

```
src/                 flat; one module = one .h + one .c or .m
  identity.h         every name of this build (bundle id, data dir, lock)
  -- core (C, no UI; linked into the app, the dev seeder and the tests) --
  document.[ch] bnbf.[ch]   the block model and its blob format   (carried)
  db.[ch] serialize.[ch] export.[ch] search_query.[ch]   (carried)
  config.[ch]               the data-directory policy + notes.ini
  image_io.[ch]             the one decoded image type: CGImageRef
  file_icon.[hm]            the system icon of an attached file, as a CGImage
  app_core.[ch]             OnApp: state, preferences, the hooks
  app_lifecycle.[ch]        the app lock, open the database, start
                            services, shut down
  action_sync.[ch]          pull outside changes to action items into notes
  action_edit.[ch]          edit an action item from outside its note
  ../../lib/shared_data/src/shared_db.[ch]  the shared database: schema, location,
                            connections (compiled in; its backups and
                            checks are Hermit OS Database Manager's, ../hermit_db)
  search_job.[ch]           a search on a worker
  utf_index.[ch]            UTF-8 byte <-> UTF-16 unit offsets
  -- UI (C and Objective-C; the app only) --
  look.h  paint.[ch]  text_layout.[ch]  doc_layout.[ch]
  note_edit.[ch]  note_view.[hm]
  editor_window.[hm]  image_viewer.[hm]
  main.m  app_delegate.[hm]  commands.[hm]  library_state.[hm]
  library_window.[hm]  library_commands.[hm]  ui_util.[hm]
  library_sidebar.[hm]  library_favorites.[hm]
  library_notes.[hm]
  library_planner.[hm]   the day planner's Notes side (the panel is
                         ../../lib/shared_ui's shared_day_planner.[hm])
  settings_window.[hm] search_window.[hm] media_window.[hm]
  apple_notes.[hm]       the one-way copy into one Apple Notes folder
                         (NotesShared through dlopen; a binding map of
                         its own, apple_notes.db, in the data directory)
  previous_meeting.[hm]  the editor's clock: finds the previous note with
                         this note's title (a calendar note only)
tests/               check.h; unit/ (*_test.c, core), features/ and ui/
                     (*_test.m, app objects), ui/scripts/*.txt, data/
tools/               dev_seed.c, seed_dev.sh, bnbf_scan.c, …
resources/           Info.plist, app_icon.png (built into app_icon.icns,
                     copied into Contents/Resources)
docs/                USER_GUIDE.md, BUILD.md, BLOCK_MODEL.md, this file, images/
dev/                 (gitignored) data/, test/, snapshots/
```

The Makefile compiles **every** `src/*.c` and `src/*.m` (a file you add is
built; a file you orphan is still built — delete it).  A `.c` file listed in
`CORE_SRCS` is core; any other `.c` is UI.

---------------------------------------------------------------------------

## 3. The core and its hooks

### The hooks (`OnApp`, `app_core.h`)

The core never includes a UI header.  What it needs from the UI it calls
through function pointers in `OnApp`, each installed once at startup by the
module that owns it and never cleared:

| Hook | Installed by | Called by | Meaning |
|---|---|---|---|
| `notify_notes_changed(app)` | library_window.m | UI after structural changes | full refresh: sidebar + notes pane |
| `notify_note_saved(app, id)` | library_window.m | the editor after a plain save | update that one row |
| `notify_outside_commit(app)` | library_window.m | action_sync.c | another writer committed: the day planner re-reads its day |
| `notify_status(app, msg)` | library_window.m | `on_app_status()` (printf-style) | status-bar event message |
| `open_note(app, id)` | editor_window.m | library_notes.m | open/raise the editor |
| `live_document(app, id)` / `live_edited(app, id)` | editor_window.m | action_sync.c | edit an OPEN note's document |
| `live_save(app, id)` | editor_window.m | action_sync.c | that editor saves now, inside the pull's transaction |
| `live_held(app, id)` | editor_window.m | action_sync.c | that editor waits for its "changed outside" answer: the pull skips the note |
| `check_editors(app)` | editor_window.m | action_sync.c | after an outside change: reload an editor whose note another writer rewrote (or, with unsaved edits, offer Reload) |
| `flush_editors(app)` | editor_window.m | `on_app_shutdown` | close every editor, each saving first |

A hook is handed only the `OnApp`; UI state is reached through
`on_library()` (library_state.h) or a module's own file-static.

### The flush-on-quit contract (`app_lifecycle.h`)

An editor holds unsaved edits for up to its autosave delay.  Nothing may end
the process, or close the database, while one does.  So:
`on_app_shutdown()` is the one way out (`flush_editors` → remove the
sync timer → close the database → release the app lock); the app delegate calls it
from `applicationShouldTerminate:`; SIGTERM is turned into `[NSApp
terminate:]`; `flush_editors` closes every editor **synchronously**, each
saving first.  A save that fails is never dropped: that editor stays open,
`flush_editors` returns FALSE, and the quit (or trash,
or delete) is cancelled with a tool panel; the close box offers "Close
Without Saving" instead.  If you add a window that holds unsaved state, it
must be flushed by this path too.  Never call `exit()` with windows open.

---------------------------------------------------------------------------

## 4. How the UI modules fit together

- **API style.**  A module's public API is C functions named
  `on_<module>_…`, declared in its header.  A class appears in a header only
  when another module must hold a typed reference (`NotesNoteView`,
  `NotesImageViewer`, `NotesLibrary`).  Callbacks between modules are `copy`
  block properties named `…_handler` (note view, image viewer), never
  delegates or protocols.
- **One install per module.**  The app delegate calls, once, in
  `open_database_and_start`: `on_editor_install`, `on_library_window_install`,
  `on_library_commands_install`, `on_library_notes_install`,
  `on_settings_install`, `on_search_install`, `on_media_install`.  A module's install function registers
  its commands (§6) and sets its hooks.
- **The library is one shared state object**, `NotesLibrary`
  (`library_state.h`): the sidebar selection (`sel_kind`, `sel_id`,
  `sel_name`), `grid_pref`, `populating`, the window (weak).  It exists from
  launch to quit even while the library window is closed.  The sidebar
  writes the selection; everyone else reads it.  `on_library_notes_for_selection`
  is THE mapping from a selection to notes.
- **Refresh rules**: structural change → `on_library_refresh_all`; one note
  saved → `on_library_notes_note_saved`; while `populating > 0`, selection
  handlers do nothing.
- **Rows.**  `NSOutlineView`/`NSTableView` items must be objects, so each
  data-source owner defines its own small record classes privately.  Identity is the note id
  / uid / (kind, id) — reselect by identity after every reload.
- **Drags** from the notes pane (the source) to the sidebar (the only drop
  target): `on_library_drag_item` / `on_library_drag_read`
  with pasteboard type `on_pasteboard_type_rows`.  Drop actions call
  `on_library_trash_notes` / `on_library_tag_notes` (library_commands.h),
  then `on_library_refresh_all`.
- **Editors** are opened with `on_editor_window_open(app, id, reveal,
  ordinal, search_term)`.  Before trashing or deleting notes call
  `on_editor_close_notes` (the two trash functions already do).  After a
  preference an editor renders from changes: `on_editor_settings_changed`.
- **The image viewer** is hosted by the editor window (over its scroll view)
  and by the media window; the host sets four handler blocks and forwards
  keys with `on_image_viewer_key_down`.

---------------------------------------------------------------------------

## 5. Adding to it

- A new command is a row of the table in `commands.m`, registered by the
  module that carries it out.
- A new constant goes in `look.h`, in its module's section; a new view
  helper in `ui_util.[hm]`, or in `lib/shared_ui` when Tasks could use it.
- A new module's install call goes in the app delegate.

---------------------------------------------------------------------------

## 6. Commands and the keyboard map

`commands.m` is the one table of commands, installed at launch
(`on_commands_install`) into the shared command module
(`shared_ui/src/shared_commands.h`, the same one Tasks uses).  Menu items,
toolbar items and context-menu items are made from it
(`shared_command_menu_item`, `shared_command_toolbar_item`); nobody
hand-builds an item for a command or writes a second dispatch scheme.

- **App scope** — works from any window, acts on the library.  Items target
  the app delegate (`run_app_command:`), which calls
  `on_library_run_command`.
- **Window scope** — items have no target; AppKit sends `run_command:` up
  the responder chain to the key window's controller.  The library
  controller calls `on_library_run_command`; an editor controller calls
  `shared_command_run` on its own table.  Controllers implement
  `validateUserInterfaceItem:` with `on_library_validate_command` /
  `shared_command_validate`.
- **To implement a command**: write `static void run_x(id target, id
  sender)` (and optionally `static BOOL validate_x(id target, id item,
  SharedCommandState *state)`), add `{ @"ident", run_x, validate_x }` to
  your module's static `shared_command_handler_t` table, and register the
  table in your install function with `on_library_add_commands`
  (library-target commands: the target is the `NotesLibrary`).  Editor
  commands (D) go in a table private to `editor_window.m`; their target is
  the editor's window controller.
- **A command with no registered handler is disabled.**  That is why most of
  the skeleton's menu is grey; your items light up when you register.
- **State on an item** (checkmark, "Hide"/"Show" wording, the list/grid
  glyph): validation builds a `SharedCommandState` from the table and
  applies it to the item after your validate function; adjust it there
  with `shared_command_state_set(state, title, icon, checked)` — never
  when toggling, or state changed elsewhere does not show.
- **Context menus**: build the `NSMenu` from the same identifiers; in
  `menuNeedsUpdate:` first select the clicked row (AppKit does not), so the
  command acts on the selection.
- **Edit ▸ Undo / Redo / Cut / Copy / Paste / Select All are not commands.**
  They use AppKit's selectors (`undo:`, `redo:`, `cut:`, `copy:`, `paste:`,
  `selectAll:`) with no target, so they work in every text field.  The note
  view implements those same selectors for the note (and
  `validateUserInterfaceItem:` for them).
- **A bare key is never destructive**; destructive commands are menu key
  equivalents with ⌘.  In `keyDown:` always mask and test the modifiers.

### Keyboard map (the `key`/`mods` columns of the table in commands.m)

| Shortcut | Command | Scope | vs. GTK build |
|---|---|---|---|
| ⌃⌥⌘N | New Note (also system-wide while Notes runs; Settings → Editor turns that off) | app | changed (matches Tasks' Quick Task, ⌃⌥⌘T) |
| ⌘, | Settings… | app | same |
| ⌘Q | Quit | AppKit | same |
| ⌘W | Close Window | AppKit | new (standard) |
| ⌘H, ⌥⌘H | Hide, Hide Others | AppKit | new (standard) |
| ⌘M | Minimize | AppKit | **changed**: was Media (library) / Code Block (editor) |
| ⌃⌘F | Enter Full Screen | AppKit | new (standard) |
| ⌘0 | Library (bring the library window forward) | app | new |
| ⌘1 / ⌘2 | View as List / as Grid | app | new |
| ⌃⌘S | Hide/Show Sidebar | app | new (standard) |
| ⇧⌘D | Hide/Show Day Planner | app | new (as Tasks') |
| ⇧⌘I | Media… | app | **moved** from ⌘M |
| ⇧⌘F | Search Notes… | app | new (works from an editor too) |
| ⌘F | Find… — library: the search window; editor: the find field | window | same |
| ⌘G / ⇧⌘G | Find Next / Previous | editor | new (standard) |
| ⌘E | Use Selection for Find | editor | **changed**: was Insert Emoji |
| ⌃⌘Space | Emoji & Symbols (AppKit adds it to Edit) | AppKit | **moved** from ⌘E |
| ⌘⌫ | Move to Trash (notes) | library | new (GTK had no key) |
| ⌘Z / ⇧⌘Z | Undo / Redo | AppKit selectors | ⌘Y for Redo **dropped** |
| ⌘X ⌘C ⌘V ⌘A | Cut Copy Paste Select All | AppKit selectors | same |
| ⌘B ⌘I ⌘U | Bold Italic Underline | editor | same |
| ⇧⌘X | Strikethrough | editor | new |
| ⇧⌘M | Code Block | editor | **moved** from ⌘M |
| ⌥⌘T | Insert Table | editor | new |
| ⌘D | Insert Date | editor | same |
| ⌘? | Help | app | new |

Keys inside the note (arrows, ⌥←/→ word, ⌘←/→ line, ⌘↑/↓ document, Return,
⌫, ⌥⌫ word, Tab / ⇧Tab between table cells, Escape) are not in the table:
the note view gets them through `interpretKeyEvents:` →
`doCommandBySelector:`, i.e. the system's key bindings, mapped onto
`OnDocMove`.  Everything marked **changed/moved/new** is a
proposal for the owner; changing one is editing one row of the table.

---------------------------------------------------------------------------

## 7. Threading

- **One SQLite connection per thread.**  `app->db` belongs to the main
  thread.  A worker opens its own (`on_db_open_existing(app->db->path,
  NULL)`, which goes through `shared_db_open_existing`), closes it,
  and only then posts its result.  Nothing in the app creates the file
  (Hermit OS Database Manager does; `on_db_open` serves the seeder and the tests):
  the main connection and every worker's refuse a missing file, so a
  database the user moved aside (a restore, a rollback) is never replaced
  by an empty one.  Capture the path and everything else the
  worker needs as locals on the main thread before starting it.
- **Workers**: `shared_background(fn, data)` (concurrent, utility QoS, one
  autorelease pool per job).  From Objective-C you may equally use
  `dispatch_async` to a global queue — wrap the body in `@autoreleasepool`.
- **Back to the main thread**: `shared_main_async(fn, data)` or
  `dispatch_async(dispatch_get_main_queue(), …)`.  UI, `OnApp`, the config
  and `app->db` are touched on the main thread only.
- **Every async result needs a staleness check** — a cancelled flag
  (`search_job.h`), a generation counter, or a weak reference that has gone
  nil.  A job that may be abandoned frees itself in its own hand-back.
- **Timers**: `shared_timer_once`/`_every` (C callback) or `NSTimer`.  A timer that must
  tick during menu tracking or a drag goes in `NSRunLoopCommonModes`.  A
  `dispatch_after` per event is not a debounce — re-arm one timer.
- **No synchronous long work on the main thread**: search already runs
  on a worker; thumbnails and the media scan
  must too (decode with `on_ui_thumbnail` on a worker).  In a note, a
  picture of more than a megapixel is decoded on a worker (`doc_layout.c`)
  and is a plain box until it is ready; a picture or file put into a note is
  read and converted on one, and inserted when it is done
  (`on_note_view_finish_inserts` waits for it).
- The development seeder (`tools/dev_seed.c`) runs no run loop: nothing it
  calls may rely on `shared_main_async` or a timer.

---------------------------------------------------------------------------

## 8. The byte-offset rule

The document addresses text by **UTF-8 byte offset**: `OnPos.offset`,
`OnRun.len`, `OnDocHit.start/len`, and every index crossing `doc_layout.h`,
`text_layout.h`, `note_edit.h`, `note_view.h`.  CoreText, `NSString`,
`NSTextInputClient` ranges and NSAccessibility count UTF-16 units.

Conversion happens in exactly two places, both through `utf_index.h`
(tested at every character width):

1. inside the text-layout backend (`text_layout.c`), per layout;
2. in the note view's linear index for the input method and accessibility
   (document position ↔ one UTF-16 offset over the note's plain text).

No interface carries a UTF-16 index; no other code converts.  An offset is
always on a character boundary — clamp positions that come from outside
(`on_utf8_from_utf16` moves an index inside a surrogate pair back to the
character's start).

The Apple Notes copy (`apple_notes.m`) converts nothing: it builds Notes'
attributed text by appending each run's bytes as an `NSString`, and the one
position it needs, the action mark, splits a run at a byte offset the walk
already stands on.  A pull from Apple Notes, when one is written, is the
third conversion site, through `utf_index.h`.

---------------------------------------------------------------------------

## 9. Memory and ownership

`leaks` on the Files app was clean while its footprint grew by 100 MB: the
rules below are about footprint as much as leaks.  `tests/ui/ui_smoke_test.m`
enforces the first four in-process.

**Images — THE RULE.**  An image shown in a view is decoded at the size it
is shown, and the view that shows it is created at that size.  An
`NSImageView` created with a zero frame (`[[NSImageView alloc] init]`,
`+imageViewWithImage:`), sized only by constraints and given its image
before layout, makes AppKit render and cache the image's **largest**
representation and keep a second copy in the view's layer (measured here:
1.2 MB for one 550 px icon, 16 MB for a 2048 px one; correct use: 16 KB).
Therefore:

- never `[[NSImageView alloc] init]` or `+imageViewWithImage:`; make image
  views with **`shared_ui_image_view(image, w, h)`** (created at the final
  frame, image set last);
- command glyphs (toolbar items, a window's own bar buttons) are SF
  Symbols from **`shared_ui_symbol(name, points)`** — template images the
  control tints for light, dark and disabled; cached.  No bundled bitmap
  icons; the app icon comes from **`on_ui_app_icon()`** (decoded at the
  About size via ImageIO; cached);
- a note's image for a thumbnail comes from **`on_ui_thumbnail(bytes, n,
  box_w, box_h, scale)`** (the bytes from `on_note_image_nth_png`) —
  capped decode, on a worker.  Never hand a full-size `NSImage` to a small
  view, a table cell, a collection item, a menu item or a button;
- the image viewer is the one place a full-size image is right; it drops it
  on close;
- table and collection cells: build the image view once per cell at its
  size (reuse identifier includes the size if sizes vary), set only `.image`
  on reuse;
- a note's decoded pictures far from the screen are dropped once they pass
  64 MB (`doc_layout.c`);
- bound every cache (`NSCache.countLimit`; the thumbnail cache keys on
  note id + `updated_at` and holds one entry per note); release decoded
  images when their window closes.

**Who owns windows.**  `NSWindow.windowController` is unretained, so every
controller has exactly one named owner that drops it in `windowWillClose:`:

| Window | Owner |
|---|---|
| library | the file-static `library_window` in library_window.m |
| editors | the registry dictionary in editor_window.m |
| Settings / Search / Media | a file-static (single window) or a file-static array (several) in the module |

`win.releasedWhenClosed = NO` always.  `windowWillClose:` is **teardown**
(dealloc is not): remove timers, cancel jobs, remove observers, nil handler
blocks, flush state — then drop the owner's reference as the last statement
(it may deallocate `self`).  Make it safe to run once only.

**Blocks.**  A block that is stored or runs later captures `self` weakly and
re-checks it:
`__weak T *ws = self; … ^{ T *s = ws; if (!s) return; … }`.
Handler-block properties are `copy`; the owner of the object that holds them
nils them at teardown.

**Observers.**  `addObserver:selector:` observers are removed in
`windowWillClose:` (or `dealloc` for non-window objects).  Block observers
(`addObserverForName:…usingBlock:`) return a token: keep it, remove it at
teardown, and do not capture the token inside its own block.  Files'
singletons never remove theirs — do not copy that into per-window objects.

**Timers and dispatch sources.**  A `shared_timer_*` callback gets an
unretained pointer (`(__bridge void *)self`); that is safe only because the
owner calls `shared_timer_cancel` in `windowWillClose:` — do so.  A repeating
`NSTimer` retains its target: invalidate it at teardown.  A dispatch source
owns its context and releases it in its cancel handler; cancel, then release.

**Core Foundation across the C/ObjC boundary** — the Create rule, no
exceptions:

- a C function that *returns* a `CGImageRef` returns it **+1**; the caller
  releases it (`CGImageRelease`) or hands it to an owner that will.  The
  model's cache slot is that owner: `block->pixels = image;
  block->pixels_free = (GDestroyNotify)CGImageRelease;`
- a function that *takes* a CF object borrows it for the call;
- under ARC, wrap and release in the same scope:
  `NSImage *i = [[NSImage alloc] initWithCGImage:cg size:s]; CGImageRelease(cg);`
- every `CTFont`, `CTLine`, `CTTypesetter`, `CFAttributedString`, `CGPath`,
  `CGColorSpace` you `Create`/`Copy` is released on every path — B: an
  `on_text_layout_t` owns its CoreText objects and `on_text_layout_free`
  releases all of them; cache `CTFont`s per (family, weight, size), do not
  create one per block;
- `__bridge` only (no ownership moves through a bridge) unless a comment
  says why; no ObjC object pointers inside C structs except
  `__unsafe_unretained` literals in `static const` tables;
- byte buffers from `image_io.h` are `malloc`'d → `free`; strings and lists
  from the core are GLib-allocated → `g_free`, `on_db_*_free`,
  `g_bytes_unref`.  A `gchar *` shown in the UI: `NSString *s = @(c);
  g_free(c);`.

**Background work** runs inside an autorelease pool (`shared_background`
provides one; with raw GCD write `@autoreleasepool { }` yourself), captures
its inputs as locals, and never reads `self.…` off the main thread.

---------------------------------------------------------------------------

## 10. Data and test data

- **One data directory** (`config.h`): `$NOTES_DATA_DIR`, else
  `~/Library/Application Support/Hermit OS/notes/`.  It holds `notes.ini`, the
  Apple Notes copy's `apple_notes.db` and the app lock `notes.lock` (held by
  the running app from launch to quit, so a second copy on the same data
  directory quits before it opens the database; `make seed` takes it too).
  Nothing is resolved from `argv[0]`, the bundle or the XDG directories; the
  home directory comes from the password database, not `$HOME`.
- **One shared database** (`../../lib/shared_data`, `shared_db.h`): Notes and
  Tasks share one SQLite file, located by `shared_db_path`
  (`$HERMIT_SHARED_DB`, else the pointer file
  `~/Library/Application Support/Hermit OS/location`, else
  `…/Hermit OS/shared_data.db`).  The schema, the WAL/busy-timeout
  connection rules and the refusal of a non-shared or synced file are the
  module's; Notes keeps none of its own.  Creating the file, checking it
  and backing it up are Hermit OS Database Manager's (`../hermit_db`): Notes only
  opens an existing file, and quits with a notice when there is none.
  The module never deletes a database's `-wal`/`-shm`; nothing in Notes
  may either.
- **Action items are shared tasks** (`db.h`, `serialize.h`,
  `action_sync.h`): a save PUSHES the fields of a `!` line that differ from
  `note_task.seen_*` (and only those) in the same transaction as the blob;
  the PULL (at launch, on `shared_db_changed` every second and on
  activation) rewrites lines whose task differs from `seen_*` and unmarks
  lines whose task was deleted elsewhere, saving open notes through their
  editor and closed ones directly.  Never write a task outside these
  paths.
- **Preferences are `notes.ini`**, not `NSUserDefaults`: read with
  `on_app_config_get*`, written with `on_app_config_set`, mirrored in
  `OnApp` fields by `on_app_prefs_load` (call it again after a write).  The
  GTK build persisted little — window sizes of search/media, the column
  layouts — and this port persists the same, in the same keys (`list_columns`
  as `key:vis,…`, not `autosaveName`), except that Search always opens at one
  size.  The keys `native_menubar` and
  `touch_assist` are GTK-only and gone.
- **`make seed`** rebuilds `dev/data/shared_data.db`: notes with #tags on
  their tag lines (the folder tags the move gave them, then their own), emoji
  on three tags and two favorites, pinned notes, three trashed notes, a note
  with every block kind (note 1), images, a 200-line note, 40 dated filler
  notes, and 13 action items — open, done, overdue, due today, undated — with
  due dates relative to today — all through the core API (`tools/dev_seed.c`).
  It refuses to run while an app holds `dev/data`.
- **`make run`** runs the app on `dev/data` in the foreground (its log, with
  `[status]` lines, on your terminal).
- **Tests** get their own directory under `dev/test/<name>`, with
  `HERMIT_SHARED_DB` inside it (the Makefile sets both; `tests/check.h`
  refuses to run otherwise).

---------------------------------------------------------------------------

## 11. Code style (the owner's rules; reviewers check them)

- **snake_case** for our own functions, methods, variables, properties,
  files and new types (`on_rect_t`); macros `UPPER_SNAKE`; new enum members
  snake_case.  AppKit overrides keep Apple's names.  **Classes** are
  PascalCase with the `Notes` prefix (`NotesLibraryWindow`), as are
  `NS_ENUM` types and their members.  The carried core keeps its names
  (`on_*` functions, `On*` types, `ON_*` enum members) — do not rename it.
  All C functions, old and new, use the one prefix `on_`.
- **K&R braces**; a function's return type and its opening brace each on
  their own line — for Objective-C methods too (`- (void)` on its own line).
- **Every function and method has a comment block**: purpose (the *why*),
  `Inputs:`, `Output:` (return and error convention).  The full block lives
  at the declaration (the header for public API); the `.m` repeats one line
  and points back.  Only `/* */`.  A behaviour change is incomplete until
  the comment is right.
- **No dead code**, no commented-out code, no unused functions, no "just in
  case" paths; no near-duplicate helpers — one definition of each constant
  (look.h), struct and helper (ui_util.h).  When something is replaced, the
  old path goes in the same commit.  A replaced function is deleted, not
  kept beside the real thing.
- ARC Objective-C in a C style: C functions for anything that needs no
  object state; classes only for views, window controllers, the app
  delegate, data records.  No nibs/xibs/storyboards, no categories, no
  custom protocols, no `@synthesize`, no bindings, no `#pragma mark`.
  Private state = properties in a class extension with explicit attributes.
  Designated initialisers are snake_case (`init_with_app:`), the inherited
  ones `NS_UNAVAILABLE`.
- **Focus ring**: off (`NSFocusRingTypeNone`) on toolbar text fields only —
  the library's `NSSearchToolbarItem` field (a focused toolbar field's ring
  is clipped and changes its measured width); everywhere else the system
  ring stays.  A toolbar search is an `NSSearchToolbarItem`, never a field
  in a plain item, which makes the toolbar taller than Tasks'.
- **Mac conventions**: standard menus and shortcuts,
  system colours for chrome, dark mode supported (every colour in look.h
  has a dark value).
- **No header bars.**  A window has an ordinary title bar.  The one
  `NSToolbar` is the library's, with `toolbarStyle =
  NSWindowToolbarStyleExpanded` (the title bar above it), as in the Files
  and Tasks main windows.  Every other window — the editor above all —
  puts its controls in the window body (the editor's format bar and status
  bar), never in an `NSToolbar` or an `NSTitlebarAccessoryViewController`.
- **Glyphs, not pictures, on controls.**  Toolbar items and a window's own
  bar buttons show SF Symbols (`shared_ui_symbol`), icon-only, as Tasks does:
  template images, so they follow light/dark and the disabled look.  The
  symbol names live in the command table (`commands.m`, `icon` column).
- **No native dialogs.**  Never `NSAlert`, an alert sheet or a custom
  sheet: every message and question is a tool panel (`shared_tool_panel.h`) — `shared_ui_notice` and `shared_ui_confirm` for
  the common cases, `SharedToolPanel` directly for anything with controls
  (Edit Tag) or several answers.  Tool panels are not modal: whatever
  must wait for the answer goes in the handler.  The one system panel kept
  is the file picker (`shared_ui_pick_path`), as in Files.
- **Type size**: the app's own text is 11 pt (`shared_look_ui_font`) —
  labels, buttons, fields, table cells, status bars, tool panels — with
  the small control size for buttons, check boxes, pop-ups and fields.
  Build a window, then call `shared_ui_use_ui_font` on its content; table cells
  use `on_ui_label_cell`.  The status bars are `shared_look_status_font`
  (11 pt, the Files and Tasks apps' status size, labels from
  `shared_ui_status_label`, centred on their capitals).  The sidebar's
  rows set their own fonts (11 pt names, a small bold Tags header, as
  Tasks' sidebar); the list's titles are the system font at its default
  size over an 11 pt tag line (`on_look_tag_line_font`); a note's own
  text in the editor keeps its size.  The status bar's
  location text is centred and an event message fades after
  `shared_look_status_hold`, as in Tasks.
- **Activation**: a row or card that stands for a note opens it on
  double-click and on Return/Enter, everywhere a list of notes or action
  items is shown.
- Zero warnings.  `-Wno-unused-parameter` applies to `.m` only (AppKit
  signatures); C keeps the warning.

---------------------------------------------------------------------------

## 12. Verification (run before you hand anything over)

```sh
export PATH=/opt/local/bin:$PATH      # MacPorts pkg-config
make clean && make                    # zero warnings
make test                             # model, core, UI smoke
make seed && make run                 # look at it, on dev/data
make ui-check                         # the UI test alone; snapshots in dev/snapshots
```

- `make test` = `build/test_document` (the model tests, GLib only), every
  `tests/unit/*_test.c` against the core, every
  `tests/{features,ui}/*_test.m` against the app objects (run from a small
  bundle so the app icon loads).
- **`tests/ui/ui_smoke_test.m`** builds the library window and editors
  in-process and checks: closed windows are deallocated (weak references go
  nil), an unsaved live edit is saved on close and by `flush_editors`, a
  blank note is deleted, forty editor open/close cycles do not grow the
  heap, and no decoded-image VM region is megabytes large (with a control
  that does the forbidden thing and must be detected).  It writes
  `dev/snapshots/library-light.png`, `library-dark.png`, `editor-light.png`
  and `editor-dark.png` (each window with its title bar and, for the
  library, its toolbar) — look at them.
  **Add your window to this test** (or a `tests/ui/<module>_test.m` of your
  own in the same style): open it, close it, assert the weak reference is
  nil; cycle it for the heap check.
- **Do not run `leaks`, `vmmap`, `footprint`, `sample` or `lldb`.**  On
  this Mac developer mode is off: each of them puts an authorisation prompt
  on the owner's screen and hangs until it is answered.  Screenshots need
  Screen Recording permission and fail.  The in-process test above is the
  substitute: exact ownership checks, a heap budget, an image-region scan
  through `mach_vm_region`, and snapshots through `cacheDisplayInRect:`.
  If the owner enables developer mode, the outside checks are: `leaks
  <pid>`; `vmmap <pid> | grep -E '\[ *(4112|4096)K'` (a 4 MB region
  matters when its type is CoreAnimation, CG image, Image IO or
  VM_ALLOCATE — `MALLOC_SMALL` arenas are also 4096K and mean nothing; this
  app's artwork is 512 px, so the same mistake shows as ~1 MB image regions
  here); `footprint <pid>` before and after exercising the UI.
- **The editor**: the acceptance test is `tests/ui/scripts/*.txt`, replayed
  through `on_note_view_feed_key/text/click` by `tests/ui/ui_probe_test.m`.
- Evidence that no live path is opened: `lsof -p <pid>` on the running app
  shows only `dev/…`, the bundle and system files; `tests/unit/config_test.c`
  pins the path policy.

---------------------------------------------------------------------------

## 13. Decisions worth knowing

- `flush_editors` is the only hook that closes editors; UI modules call
  `on_editor_close_notes`, `on_editor_close_all` and
  `on_editor_settings_changed` in `editor_window.h` directly.
- No Core Foundation ownership crosses a block: the image viewer's
  `image_handler` returns an `NSImage`; `on_note_view_image_png` (a C
  function) returns the stored bytes, borrowed.
- Layout geometry is `double` (Core Text is fractional), and
  `text_layout.c` is plain C because Core Text is a C API.
- Rows of tables are small private record classes of the module that shows
  them; selection is set by `on_library_sidebar_select`.
- `insert-emoji` opens AppKit's character palette, which inserts through the
  note view's text input.

---------------------------------------------------------------------------

## 14. Known hazards (inherited or open)

1. **A note that fails to load is never a blank note** (fixed).
   `on_note_document_load` returns NULL when the read fails or the blob is
   malformed or from a newer format; the editor then refuses to open (a
   tool panel says so), and a headless action edit fails.  An empty
   document is never handed out in its place,
   so neither the blank-means-delete rule nor a save can reach the note.
2. **Two copies of the app on one data directory** (fixed; other WRITERS of
   the shared database — Tasks, an agent — are expected and handled by the
   pull, `action_sync.h`).  The app
   takes the data directory's lock (`on_app_lock_take`, app_lifecycle.h)
   first thing at launch, before it opens the database or shows a window,
   so a second copy never has the database open; the development seeder
   holds the same lock while it writes, so an app cannot start in the
   middle of it.
3. **Search semantics** still come from GLib (`GRegex`, `g_utf8_casefold`);
   they change when GLib is removed, not before.
4. **LSMinimumSystemVersion** is the macOS version the app was built on, as
   MacPorts' GLib was (26.0 here), not 14.0, until GLib is gone; sources still
   compile against a 14.0 deployment target, so newer-API use is caught now.
