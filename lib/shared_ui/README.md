# shared_ui — the interface the Hermit OS apps share

The apps show the same elements built the same way: the tool
panel with its blue hero strip, the sidebar's split view that remembers
its width, the table that selects on mouse-down and opens on Return, the
emoji slot of Edit Tag, status labels, the file picker, glyphs and icons.
This directory holds the modules they compile in, each app the ones it
uses, so each of those exists once and the apps cannot drift apart.  "Both"
below means Notes and Tasks:

- `src/shared_look.h` — the sizes and colours of the shared elements
  (plain C, so an app's C code can use it); each app keeps a `look.h`
  for what only it has.
- `src/shared_ui.[hm]` — the helpers: `shared_ui_color`,
  `shared_ui_symbol`, `shared_ui_app_icon`, `shared_ui_image_view`,
  `shared_ui_notice` / `shared_ui_confirm` / `shared_ui_pick_path`,
  `shared_ui_open_in_files`,
  `shared_ui_status_label`, `shared_ui_use_ui_font`, `SharedTable`,
  `shared_grid`,
  `shared_ui_reload_keeping_selection`,
  `SharedSplitController`, `shared_ui_emoji_field`, tag labels,
  formatting, and `shared_ui_show_about`, every app's About panel.
- `src/shared_favorites.[hm]` — `shared_favorites_bar`, the Favorites bar
  under both library windows' toolbars: the app gives it titles, ids and
  the saved order, and answers a click, a drag into another order and a
  right-click.
- `src/shared_order.[hm]` — a saved order as a list of ids
  (`shared_order_permutation`, `shared_order_text`): plain C, used by
  both Favorites bars and by Tasks' task orders.
- `src/shared_commands.[hm]` — the command table: an app installs one
  table of its commands (identifier, title, shortcut, scope, glyph,
  tooltip); menu items, toolbar items and bar buttons are made from it,
  and modules run and validate commands through handler tables
  (`shared_command_run`, `shared_command_validate`, `SharedCommandState`).
- `src/shared_sidebar.[hm]` — the library windows' sidebars: the list on its
  material, a row's cell (label, count, star), and the questions about a tag
  (Edit Tag, Clear Tag).  Notes, Tasks, Shepherd and Sparrow.
- `src/shared_tag_popup.[hm]` — `SharedTagPopup`, the list of known tags
  offered while one is being typed (Notes, Tasks).
- `src/shared_menus.[hm]` — the standard parts of every app's menu bar: the
  end of the app menu (Services, Hide, Quit), the Edit items, Enter Full
  Screen and the Window menu.
- `src/shared_list_pane.[hm]` — `shared_list_pane`, a list of records: sortable
  columns, a search, a row's menu, and a selection that survives a reload
  (Shepherd's lists, Drives' drives, Audit's findings and events).  An app subclasses it to say what its
  cells show.
- `src/shared_menu_bar.[hm]` — `shared_menu_bar_item`, for an app that lives in
  the menu bar: Minimize and Close hide its window there, and with none open it
  leaves the Dock (Shepherd, Drives, Sparrow, Audit; Pomodoro on Minimize only).
- `src/shared_hotkey.[hm]` — an app's one system-wide shortcut (Tasks' Quick
  Task ⌃⌥⌘T, Notes' New Note ⌃⌥⌘N).
- `src/shared_login_item.h` — the state and action of a Settings check box that
  starts the app at login (the Database Manager, Drives, Sparrow, Audit).  A header
  alone; an app that includes it links ServiceManagement.
- `src/shared_settings.[hm]` — `shared_settings_window`, THE Settings
  window of every Hermit OS app that has one (AppCleaner, Audit, Browser, the
  Database Manager, Drives, Files, go_fish, Notes, Pomodoro, Shepherd,
  Sparrow, Tasks, Vault): a row of sections under the title, each a
  full-colour tile icon over its label as in Mail's settings, that puts the
  section's pane in the window and sizes the window to it; sections with
  tables stretch.  An app subclasses it, builds `shared_settings_section`s
  (most from a list of rows) and calls `install_sections:`.  Its sizes are the
  `shared_look_settings_*` values in `shared_look.h`.
- `src/shared_tool_panel.[hm]` — `SharedToolPanel`, the apps' only dialog,
  and `SharedHero`, the blue strip of Tasks' reminders window.
- `src/shared_progress.[hm]` — `shared_progress`, a tool panel with a bar, a
  line and Cancel for long work on another thread (AppCleaner's scans,
  Audit's questions to Claude, Files' archives, Shepherd's backups).
- `src/shared_notice.[hm]` — notifications in Notification Center: asking for
  leave, showing one, with a button if wanted, and hearing the click (Audit,
  Drives, Tasks).
- `src/shared_subprocess.[hm]` — `shared_subprocess_run`, another program run
  to its end with its input, output, a time limit and a way to stop it (its
  output as bytes from `shared_subprocess_data`), and
  the quoting of words for a shell (AppCleaner, Audit, Drives, Files,
  Shepherd, Sparrow); `shared_admin_run`, a shell command run as
  root once macOS has asked for an administrator's password (AppCleaner,
  Audit); `shared_claude_path` finds Claude Code (`shared_claude`).
- `src/shared_claude.[hm]` — `shared_claude_ask`, a question to the user's own
  Claude Code that it answers with a JSON list, and `shared_claude_text`, one
  it answers in words.  It gets no tools and none of
  the user's instructions, hooks or MCP servers; a missing sign-in is retried
  and explained, and a failure logged (AppCleaner's orphans, Audit's advice, Sparrow's
  summaries).
- `src/shared_day_planner.[hm]` — `SharedDayPlanner`, the day planner
  panel both library windows show at their right: a day's hours with its
  scheduled tasks and calendar events, the date header, the
  current-time line.  The app's delegate loads the day and decides the
  gestures: Tasks moves, stretches and drops sessions; Notes is read-only
  and opens an event's note on a double-click.
- `src/shared_calendar.[hm]` — the macOS Calendar (EventKit) both apps
  read: access, the calendars, a day's events with their attendees, the
  change notification, and `SharedCalendarSection`, the Calendar section of
  both Settings windows.  Its settings (on/off, shown calendars, the
  calendar Tasks' sessions go to) are shared by the apps, kept in the
  shared database through the app's `SharedCalendarSettings`.

The conventions are the apps': the appearance is followed by dynamic
colours, no `NSAlert` or sheet is shown (go_fish's Settings,
Browser's certificate panel and Vault's documents still do), an image view is created at
its final size before it gets its image, Return never performs a
destructive action.

## Installation

Nothing is installed.  Each app compiles the modules its Makefile
names in `SHARED_UI` (all of `src/*.m` when it names none, as Notes and Tasks)
into itself from `SHARED_UI_DIR` (default `../../lib/shared_ui` from an app's
folder in the Hermit OS repository).  `make test` runs this module's own
tests; the UI probes of Notes and Tasks (`make ui-check` in each) exercise the
panels and tables on screen.  See `docs/BUILD.md`.
