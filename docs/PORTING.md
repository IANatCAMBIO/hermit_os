# Moving Hermit OS to another toolkit

Notes and Tasks were GTK 4 apps (Linux and macOS) before they were AppKit
ones. This is what that move taught, kept for the next one, in whichever
direction: what can be carried, where the seams are, what a toolkit has to
provide, what went wrong, and an order to do the work in.

- [Where the old code is](#where-the-old-code-is)
- [What carries and what does not](#what-carries-and-what-does-not)
- [What a toolkit has to provide](#what-a-toolkit-has-to-provide)
- [The hard pieces](#the-hard-pieces)
- [Decide before writing any code](#decide-before-writing-any-code)
- [An order of work](#an-order-of-work)
- [Lessons that hold for any toolkit](#lessons-that-hold-for-any-toolkit)
- [What is AppKit's alone](#what-is-appkits-alone)
- [How to know the port is right](#how-to-know-the-port-is-right)

## Where the old code is

| What | Where |
|---|---|
| Tasks' GTK interface, with its Makefile and documents | tag `gtk_reference` of this repository, in `apps/tasks/docs/porting/gtk_reference/` |
| The feature-by-feature maps of both GTK apps, and the AppKit playbook written from Files | the same tag: `GTK_PORTING_MAP.md` and `FILES_PLAYBOOK.md` in `apps/tasks/docs/porting/` and `apps/notes/docs/porting/` |
| Notes' GTK app | commit `51ec5a4` of the archived `IANatCAMBIO/Notes` repository |

The tag names commit `6dfe899`. To read a file from it without checking it
out:

```sh
git show gtk_reference:apps/tasks/docs/porting/gtk_reference/kanban.c
```

The maps are parity checklists as well: every window, menu, dialog, column
and shortcut the GTK apps had. Take today's features from the user guides
instead; the apps have moved on since.

## What carries and what does not

In both apps `src/*.c` is the core and knows no toolkit, and `src/*.m` is
the interface. The rule that makes a port possible is that **the core never
calls the interface**: it changes data and announces it (Tasks' event bus in
`task_app.h`, Notes' hooks in `app_core.h`), and the windows listen.

| Layer | Carries? | Notes |
|---|---|---|
| `lib/shared_data` | as it is | plain C and SQLite; timers and background work go through `shared_loop.h`, which is the one file to rewrite where libdispatch is missing |
| The cores of Notes and Tasks | yes, with GLib | GLib is still used for strings, arrays, dates and Unicode. It is an advantage for GTK and a dependency to remove for anything else |
| Logic that was once inside windows | yes | sort orders, saved orders, board drops, what the editor's fields mean, row contents, the note editor's rules (`task_sort`, `task_order`, `task_board`, `task_edit`, `task_rows`, `note_edit`): all plain C with unit tests |
| Notes' document model and its layout | nearly | `document.c`, `bnbf.c` and `doc_layout.c` are plain C; only `text_layout.c` (text shaping) and `paint.c` (drawing) call the system |
| `lib/shared_ui` | the headers, as a specification | it is the toolkit layer of the suite. Port it first: every app is mostly made of it |
| `src/*.m` | no | rewrite; the behaviour is the specification |
| Files, go_fish, AppCleaner, Vault, Markdown Preview, Drives, Sparrow, Audit, Shepherd, Santa Cam | mostly no | they are about macOS itself (Finder, windows of other apps, bundles, the pasteboard, Quick Look, mounted volumes, network extensions, Endpoint Security, processes and Terminal's windows, the camera). Porting them is a new app, not a port |
| Browser, the Database Manager, Solitaire, Pomodoro, Santa Cam's motion detector | the `src/*.c` files | plain C without a toolkit (Browser's store and control socket, the backups and checks, the rules of the game and of the timer); their windows are AppKit, and Browser's pages WebKit |

When something in a `.m` file turns out to be a decision rather than a
drawing (a comparison, a rule about what a drop means, a parser), move it
into the core with a test **before** porting. Rewriting it inside the new
view is how two versions of one rule start to differ.

## What a toolkit has to provide

Check the candidate against this list first. The right-hand column is what
the apps use today.

| Need | Today |
|---|---|
| A table with variable row heights, multiple selection, sortable and hideable columns, row drags | `NSTableView` through `SharedTable` |
| An editable text view is **not** enough for Notes: text shaping with caret, hit-testing and selection boxes for a given width | Core Text (`text_layout.c`); Pango in GTK |
| Input methods, dead keys and the emoji picker in a view you draw yourself | `NSTextInputClient`; `GtkIMContext` |
| A clipboard that carries a private format beside text and images | `NSPasteboard` |
| Drags with several items, a ghost image and a position between rows | AppKit drag sessions |
| Timers, a call back to the main thread, background work | `shared_loop.h` on libdispatch |
| Light and dark colours that change while the app runs | dynamic colours in `shared_look.h` |
| A split view that remembers its width and can hide a side | `SharedSplitController` |
| One command table feeding menus, toolbar, shortcuts and context menus | `shared_commands.h` |
| Notifications, a system-wide shortcut, a calendar | `UNUserNotificationCenter`, Carbon, EventKit: each is behind one file |
| Drawing a window into a picture in-process, for the interface tests | `cacheDisplayInRect:` |
| An accessible text view | `NSAccessibility`; `GtkAccessibleText` |

## The hard pieces

In both apps, in the order they hurt:

1. **Notes' text layout.** The document counts text in UTF-8 bytes. Pango
   does too; Core Text, and most other toolkits, count UTF-16 units. Convert
   with one set of functions (`utf_index.h`) and nowhere else: one wrong
   conversion cuts a character in half and corrupts the note. Line breaking,
   caret positions at wrapped line ends and emoji have to agree with
   hit-testing. Core Text draws neither strikethrough nor a highlight behind
   text; both are drawn by hand.
2. **The note view's input**: marked text from an input method over a model
   made of blocks, selections across tables and pictures, and copy and paste
   of the private format.
3. **Do not swap the note view for the toolkit's own rich text widget.** The
   first GTK version was one. Checkboxes, tables, pictures and action items
   had to be faked inside it, and most of its bugs came from there
   (`apps/notes/docs/BLOCK_MODEL.md`).
4. **Tasks' tall rows**: styled text, different heights, dimming that depends
   on the selection, and a checkbox that updates in place without losing the
   selection or the scroll position.
5. **The Kanban board**, which no toolkit has: cards, lanes, a multiple
   selection, a ghost, a slot marker, Escape, and a drop that changes both
   status and order.
6. **Tasks' editor**: a window that grows and shrinks by exact amounts with
   its top edge fixed, and saves as you type without overwriting the field
   you are in.
7. **The plumbing nobody sees**: where files live, one copy of the app at a
   time, flushing every editor on every way out of the process. Its bugs lose
   data without a message.

## Decide before writing any code

Every one of these cost rework when it was left open:

- **Does the new app share the old one's data?** Sharing the database works:
  it is made for several writers. Sharing a settings file does not: the last
  writer wins. Give the new app its own settings file and name.
- **Which wins, parity or the platform's conventions?** The answer here was
  the platform's: its shortcuts, menu layout, dialogs and text editing keys,
  with no imitation of the old toolkit's.
- **What is the specification?** The running app and its source, not its
  documents. A dozen statements in the old documents described features that
  were never there.
- **Dark mode from the first day.** Every colour gets two values when it is
  written, or it is found missing one by one.
- **The names**: bundle identifier, data folder, lock. Here they are one file
  per app, `src/identity.h`.

## An order of work

1. **A sandbox that cannot reach real data.** Every run and test names its
   data folder and database by environment variable (`HERMIT_SHARED_DB`,
   `TASKS_DATA_DIR`, `NOTES_DATA_DIR`), and the tests refuse to start
   without them. A real database was destroyed once before this existed.
2. **The core alone**: it builds and passes its unit tests with no toolkit on
   the link line. Check with `nm -u`, not by reading.
3. **`shared_loop.h`**, if libdispatch is not there. A core whose timers never
   fire does not crash; it just never finishes a backup or a check.
4. **`lib/shared_ui`**: colours and sizes, command table, table, split view,
   tool panel, Settings window.
5. **Tasks before Notes.** It exercises every shared piece and has no text
   engine.
6. **One window at a time**, each with its own files, behind headers agreed
   first, with stubs so that the app runs at every commit. The shell and the
   editor come first; everything opens from one or into the other.
7. **Notes' text layout, then its view.** They are the critical path of Notes
   and nothing in Notes can be judged until they work.

## Lessons that hold for any toolkit

**Data**

- Never destroy the old thing before the new one is complete: write beside
  it, then swap, and put the old one back on failure.
- A file that fails to load is not an empty file. Refuse to open it; an empty
  editor will save itself over the original.
- One database connection per thread. Copy every setting a worker needs
  before it starts.
- State several windows share must be read again when another window saves it.
- Code that "migrates" on every launch undoes the user's choices.

**Refresh**

- Reselect by identity after a reload, never by row number.
- Never reload a table while one of its cells is being edited, or while the
  row's own handler is running.
- One function reloads a table and one function makes a cell's text; every
  second copy drifted.
- Drop pending saves before closing a window, and take listeners away before
  the thing they point at.

**Threads and time**

- No file or network access on the main thread, not even one attribute per
  row.
- Every background result carries the number of the request it answers, and
  is dropped if a newer one has started. Compare the request, not its
  arguments.
- Do not post to the main thread for every progress event; record under a
  lock and draw on a timer.
- A delayed call per event is not debouncing. Keep one pending flag.
- Timers that count elapsed time stop while the computer sleeps. Whatever
  they start must also be right when it runs late.

**Speed**

- Cells are the cost of a list, not the data. Cache formatters and icons,
  measure widths in the background, and round widths up.
- Decode pictures at the size they are shown. A full-size icon in a
  zero-size view costs four megabytes.
- Put a limit on every buffer that grows: logs, histories, samples, caches.

**Interface**

- A key pressed on its own never destroys anything, and Return never picks
  the destructive button.
- Use the platform's standard commands for cut, copy, paste and undo, or
  they stop working inside text fields.
- Rows select when the button goes down.
- When a workaround needs a second workaround, the wrong control was chosen.
  Look for the standard one again.
- Say why something is empty.

**Building**

- Track header dependencies from the first Makefile. A stale object once hid
  a call to a function that no longer existed.
- Zero warnings, always, with none silenced for the whole build.
- Delete replaced files in the same change: the Makefiles compile whatever is
  in `src/`.

## What is AppKit's alone

These solve AppKit problems and should be left behind, not translated:
window controllers kept alive until their window closes, weak references in
blocks, first responder set one turn of the run loop late, toolbar items
measured by alignment rectangle, the arithmetic for "scroll to top" under a
floating table header, and `NSRunLoopCommonModes`. The GTK apps had their own
set (measuring workarounds, custom tooltips, a pad after emoji for Pango),
and dropping all of it was right.

## How to know the port is right

- The core's unit tests pass unchanged.
- `apps/notes/tests/ui/scripts/*.txt` are typed and clicked into the note
  view through three functions (`on_note_view_feed_key`, `_text`, `_click`)
  and check the resulting blocks and caret. Keep those three functions and
  the same scripts test any toolkit.
- A note read and saved without a change is the same bytes.
- The interface tests build the real windows, write a light and a dark
  picture of each, and check that closed windows are released. Look at the
  pictures.
- Both versions on one database: a change in either shows up in the other
  within a second and overwrites nothing.
