# Notes ↔ Tasks UI alignment — findings (2026-10-16)

The goal is for the sister apps to share interface elements as closely as
possible, both in what users see and in the code. This file records a
read-only comparison: four parallel reviews whose key claims were checked
against the code. Nothing here has been changed yet.

Paths: `N/` = `notes/src/`, `T/` = `tasks/src/` (under `~/src/`).
Line numbers are as of 2026-10-16 and may drift.

Already done: the toolbar search item. Both apps now use `NSSearchToolbarItem`.

## 1. Different class or structure behind the same element

| Element | Notes | Tasks | Suggested target |
|---|---|---|---|
| Sidebar view | `NotesSidebarOutline : NSOutlineView`, used as a flat list (N/library_sidebar.m:151, 718-743); `SidebarItem` objects | `TasksTable : NSTableView` in `TasksSidebar : NSView` (T/sidebar.m:96-143); C `task_sel_t[]` + pure-C `task_sidebar_pick` | Table view (Tasks); a C row struct plus a testable pick rule |
| Sidebar container | `NSSplitViewController`, system thin divider, `canCollapse`, initial width 180, fits to content, width and visibility NOT saved (N/library_window.m:145-158, 200, 244-248) | Constraints set up by hand, 1 pt `NSBox` edge + custom 7 pt `TasksSidebarGrip` drag loop, default 200, `sidebar_width`/`sidebar_visible` saved (T/library_window.m:295-341, 535-650, 1599-1665) | Split view controller (Notes) + saving width and visibility (Tasks). Check that a sidebar `NSSplitViewItem` avoids the required-constraint problem Tasks' comments describe |
| Select on mouse-down | Helper function `on_ui_select_on_mouse_down` + `vetted_selection` (N/ui_util.m:466-504); asks `selectionShouldChange…` but does NOT skip an `NSButton` | Subclass `TasksTable mouseDown:` + `delegate_selection` (T/ui_util.m:207-254); skips buttons but does NOT ask `selectionShouldChangeInTableView:` | One helper with both checks |
| Custom-content dialogs (Edit Tag, date pickers) | Floating tool panels | Window sheets via `tasks_ui_sheet` (T/ui_util.m:331-406; T/sidebar.m:493; T/editor_window.m:2487; T/day_planner.m:1422) | Tool panels; retire `tasks_ui_sheet` |
| Tool panel API | Class `NotesToolPanel` that takes any content; handler returns an error string that keeps the panel open (N/tool_panel.h:15-85) | Function `tasks_tool_panel_show`, message only, + `destructive` flag; public `TasksHero` uses stack views (T/tool_panel.h:27-73, tool_panel.m:42-132) | Notes' API + Tasks' hero and destructive flag |
| Command table | Commands named by string (`on_command_t {ident,title,key,mods,scope,icon,tip}`), responder chain, `validateUserInterfaceItem:`, per-module handler tables; `mods` = full mask (N/commands.h:47-73, commands.m:26-272) | Enum `TasksCommand`, `tasks_command_spec_t {command,owner,ident,…,tooltip}`, fixed target + `tag` + `representedObject` parameter, `validateToolbarItem:`/`validateMenuItem:` → `TasksCommandState` → `tasks_command_apply`; `mods` = in addition to ⌘ (T/commands.h:41-122, commands.m:10-253) | Notes' identifiers and responder chain + Tasks' state object and parameter; full modifier masks; field name `tooltip` |
| Context menus | `menuForEvent:` override; a right-click SELECTS the row and refreshes the pane (N/library_sidebar.m:193-198, 434-453); list column menu uses one-off items | `table.menu` + `menuNeedsUpdate:` + `clickedRow`, selection unchanged, tag id passed as a parameter (T/sidebar.m:142, 440-450); column items are commands | Tasks |
| Table classes | `NotesActivatingTable` (Return/Enter → doubleAction; opens all selected) (N/activation.m:27-74) | `TasksTable`/`TasksListTable`; Return handled in the pane `keyDown:` (T/task_list.m:1443-1459); Kanban has no Return | Activation in the table class (Notes) + button skip |
| Settings window | `NSPanel` with Utility style, everything 11 pt small (`on_ui_use_ui_font`), literal spacing, indent 12 (N/settings_window.m:360-416) | Standard `NSWindow`, 13 pt regular controls, named constants (`tasks_look_form_*`), no indent (T/settings_window.m:516-521, 1281-1362) | Decide one type and type scale |
| Window size and position | `setFrameAutosaveName`, `minSize` (frame), defaults 900×620 in look.h | Saved by hand in config (`win_x/y/w/h`, Compact sizes), dynamic `contentMinSize`, defaults 980×640 in task_config.c | `contentMinSize` in Notes; Tasks defaults → look.h |
| Done strike-through | Custom `on_ui_strike_key`, drawn by `NotesCellLabel`, on every cell of a done row (N/ui_util.m:381-427) | AppKit `NSStrikethroughStyleAttributeName`, title line only (T/row_text.m:93) | Agree mechanism and scope (title only is cleaner) |
| Colours | `on_look_color_t {light,dark}`; `on_ui_color` makes a NEW dynamic colour on every call (N/ui_util.m:44-54) | `TasksColor` enum + spec table, made once (`dispatch_once`), dimmed-colour cache (T/look.m) | Tasks, keeping Notes' pure-C header guard |
| Status bar label | Shared `on_ui_status_label` (N/ui_util.m:338-355), baseline-centred | Private `status_label` (T/library_window.m:453-466), centerY | Shared helper |

## 2. Visible differences

- **Confirm dialog default (safety):** Return picks Cancel in Notes (`N/ui_util.m:169-178`), but the destructive action in Tasks (`T/ui_util.m:275-284`). Make Return never destroy anything.
- **Status bar:** font 9 pt (`on_look_status_font`) vs 11 pt (`tasks_look_status_font`). Left label left-aligned vs centred. Truncation middle vs tail. Messages cleared after 4 s with no fade (a literal, N/library_window.m:12) vs held 3 s and faded over 1 s (look.h constants).
- **Dark-mode due colours** (N/look.h:142-144 vs T/look.m:23-25):
  - overdue: 1.0/.482/.447 vs .965/.380/.318
  - today: .898/.753/.482 vs .973/.894/.361
  - ahead: .341/.808/.561 vs .341/.890/.537
- **Text size in dialogs:** Notes 11 pt; Tasks' buttons and messages are the 13 pt system size (T/tool_panel.m:185, 278).
- **Default sidebar width:** 180 vs 200. Notes fits the sidebar to its content (up to 50% of the split); Tasks doesn't.
- **Favorites bar:** `*_favorites_bar_h = 28` excludes the 1 pt rule in Notes but includes it in Tasks, so Tasks' strip is 27 pt and its buttons sit half a point off-centre. Notes clips to bounds; Tasks doesn't. Tasks' button sizes are local, Notes' are in look.h. The two files are near-copies.
- **Edit Tag:**
  - Notes: grid panel, "Tag:"/"Emoji (optional):"/"Favorite:", plain emoji field + "Pick…", OK/Cancel, error shown in the header strip.
  - Tasks: sheet, `TasksEmojiField` (one character, opens the palette), Cancel/Save, error shown in the status bar.
  - Suggested: Notes' panel + Tasks' emoji field.
- **Tag suggestions:**
  - Notes: matches the start of a name only, max 8, first pre-selected (N/note_view.m:1277-1312).
  - Tasks: start then anywhere, no limit, nothing pre-selected (T/editor_window.m:1327-1352).
  - Suggested: share one rule.
- **Times:** 24 h `MMM d, yyyy HH:mm` (N/ui_util.m:522-546) vs 12 h `%I:%M %p` (T/task_dates.c). Neither follows the locale.
- **Sorting:** date "ascending" means newest first in Notes but oldest first in Tasks. Notes uses one sort key with a localized compare and doesn't save its sort. Tasks uses several keys, a case-folded compare, and saves its sort (`task_list_sort`).
- **List text size:** 11 pt centred (Notes) vs 12 pt top-aligned (Tasks).
- **Table setup:** Notes uses the system row stripes and the default `intercellSpacing`. Tasks uses custom `TasksColorRowStripe`, zero spacing, and a custom `TasksHeaderCell`. Notes allows column reordering; Tasks doesn't.
- **Checkbox column:**
  - Notes: a bare small `NSButton`, 24 pt, not centred.
  - Tasks: regular size, wrapped in a cell view, centred, 28 pt.
- **Autosave:** NSTimer 1.2 s (Notes) vs `dispatch_after` with a generation counter, 0.6 s (Tasks). On a failed save at close, Notes offers "Close Without Saving"; Tasks refuses to close.
- **Editor placement:** Notes always lower-right, margin 12, inline code. Tasks cascades; only Quick Task uses `tasks_ui_place_lower_right`, margin 15.
- **Sidebar counts setting:** Notes `sidebar_counts`, default off, views + tags. Tasks `sidebar_tag_counts`, default on, tags only.
- **Toolbar identifiers:** bare (`new-note`) vs prefixed (`tasks.new-task`). Notes doesn't set `allowsUserCustomization = NO` explicitly.
- **Search item:** Notes sets `label`; Tasks has a tooltip and Escape-to-clear.
- **File picker:** Notes `on_ui_pick_path` is always app-modal; Tasks attaches a sheet when it has a parent window. Tasks' Welcome builds its own `NSOpenPanel`.
- **Settings:** the database health plate differs (fill colour, 9 vs 11 pt, copy affordance, LED as emoji vs a tinted ●). Backup field widths 52 vs 56/44. The radio helper exists only in Notes.
- **Main menu:**
  - Notes `make_item` takes the full modifier mask; Tasks always adds ⌘.
  - Help: a README item in Notes vs a `TasksCommandHelp` command in Tasks.
  - Notes has no ⌘O for Open Database.
  - ⌘⌫ means Move to Trash in Notes and Delete Task in Tasks.
- **About panel:** duplicated credits builder; date formatting fixed (Notes) vs localized (Tasks).

## 3. Bugs found

| App | Bug | Where |
|---|---|---|
| Notes | Ticking an Action Item's checkbox on an unselected row drops the current selection first (no button skip) | N/ui_util.m:494-504 |
| Notes | Sidebar `allowsEmptySelection` left at YES: ⌘-click deselects, but the library keeps the old selection | N/library_sidebar.m:~720, 602-603 |
| Notes | A right-click on a sidebar row changes the selection and refreshes the notes pane | N/library_sidebar.m:439-441 |
| Notes | The Action Items table's `rowHeight` is never set (only the list's is) | N/library_notes.m:~989 |
| Notes | The due tint stays on a selected row (`struck` hard-sets the colour) | N/library_notes.m (`struck`, Action Items cells) |
| Notes | 🗑 for Trash lacks U+FE0F, so it may draw as a plain glyph | N/library_sidebar.m:~290 |
| Notes | The whole sidebar is rebuilt just to update counts on an action toggle | N/library_notes.m:~1238 |
| Notes | Stale comments: view order and "opening the Tags" | N/library_sidebar.h:6-7, 44; N/library_state.h:38-39 |
| Notes | `on_look_tool_field_w` is unused; the editor's 480×360 minimum is a literal | N/look.h:137; N/editor_window.m:~580 |
| Tasks | `view_changed` scrolls to `NSZeroPoint`, so the first row can hide under the headers (should scroll to `-insets.top`) | T/task_list.m:917 |
| Tasks | The "Tags" header shows even with no tags | T/sidebar.m:211 |
| Tasks | `TasksColorSidebarBackground/Text/Selection` are unused | T/look.h:151-153, look.m:26-28 |
| Tasks | Stale comments: "six columns", "the handle", "small generic pill", kanban alpha note | T/task_list.m:14, 1185, 1527; T/kanban.m:1141 |
| Tasks | `tasks_look_toolbar_icon`'s comment is misleading (the toolbar doesn't use it) | T/look.h:38 |
| Tasks | Reminders window duplicates the tool-panel button sizes locally; its bar is 31 vs 40 | T/notify_window.m:28-31 |
| Both | Type-select can't reach rows that start with an emoji (needs `typeSelectStringForTableColumn:`) | both sidebars |
| Both | Sidebar accessibility reads the emoji and the count as separate items | both sidebars |

## 4. The same helper written twice

| Job | Notes | Tasks |
|---|---|---|
| Symbol image | `on_ui_symbol(name, pts)` | `tasks_icon` / `tasks_symbol` |
| App icon | `on_ui_app_icon()` | `tasks_app_icon(size)` |
| Sized image view | `on_ui_image_view(img,w,h)` | `tasks_image_view(img,size)` |
| Notice / confirm / pick | `on_ui_show_notice`, `on_ui_confirm`, `on_ui_pick_path` (window last) | `tasks_ui_notice`, `tasks_ui_confirm`, `tasks_ui_pick_path` (parent first) |
| Pin edges | `on_ui_pin_edges` | static `pin_edges` (T/library_window.m:474) + inline loops |
| Status label | `on_ui_status_label` | static `status_label` |
| Lower-right placement | inline in N/editor_window.m:625-637 | `tasks_ui_place_lower_right` |
| Tag label | `on_ui_tag_label(emoji,name)`, no NULL check | `tasks_tag_title(tag)` → C `task_tag_label` |
| Flipped view | `NotesFlippedView` | private `TasksSettingsForm` |
| Radio sync | `on_ui_select_radio` | inline code |
| Headings | settings `heading()` bold 11 | `section_label()` bold 13 + editor `heading_label()` bold 12 |
| Wrapped secondary text | `note_text` | `wrapping_label`, `note_label` |
| Spacer | — | three copies in Tasks |
| Byte/date formatting | cached `on_ui_format_bytes/date` | inline calls |
| Column fitting | `fitted_width:column:` / `fit_columns:full:`, constants `fill_col_min_w`, `fit_col_min_w`, … (N/library_notes.m:60-70, 1500-1584) | `fitted_width:` / `fit_columns_if_pending` / `place_task_column`, `task_col_min_w`, `data_col_min_w`, … + width cache, retry, resize hook (T/task_list.m:84-100, 981-1106) |
| Sidebar cell + count label | hand-built (N/library_sidebar.m:535-574), constants in look.h | near-copy (T/sidebar.m:369-414), literal 4/-4/-6, local `row_h` |
| Favorites bar | N/library_favorites.m | T/favorites_bar.m (near-copy) |
| Look names | `on_look_tool_hero_h`, `on_look_toolbar_search_w`, `on_look_editor_screen_margin` 12, `main_pane_min_w` 400 | `tasks_look_hero_h`, `tasks_look_search_w`, `tasks_look_screen_margin` 15, `pane_min_w` 320 |

## Suggested order of work

1. Confirm dialogs: Return never destroys (both apps).
2. Fix the bugs in section 3.
3. One look scheme: the same names apart from the prefix. Decide status font, sidebar width, screen margin and dark due colours. Move Tasks' local literals into look.h.
4. Sidebar: table view + split view controller + saved width and visibility; `menuNeedsUpdate:`/`clickedRow` menus; no empty selection.
5. Tool panels: Notes' API + Tasks' header strip and destructive flag; 11 pt; remove `tasks_ui_sheet`.
6. Commands: Notes' identifiers and responder chain + Tasks' state object and parameter; full modifier masks.
7. Long term: a shared UI source folder compiled into both apps, like `shared_data`, so helpers stop drifting.

## Status (2026-10-16, after the first pass)

Steps 1–6 were worked through, one commit per step per app (Notes `0fbed42`…`2999dea`, Tasks `83dad48`…`35c693a`). Both apps build with zero warnings and pass `make test` and `make ui-check`.

Done:

- **1** Cancel is the default button of every confirm in Tasks too; the tool panel takes the index of the destructive button, never 0.
- **2** Every bug in §3 except the Tasks sidebar container items that belong to step 4. Notes: button skip on mouse-down, no empty sidebar selection, right-click leaves the selection alone (menu items carry the row, `on_sb_ref_t`), actions row height, due tint on selected rows, counts refreshed in place, 🗑︎ glyph, type-select and VoiceOver on sidebar rows, unused constant and literal, stale comments. Tasks: scroll to the top under the headers, no Tags header without tags, unused colours, stale comments, the reminders window on the tool-panel sizes, type-select and VoiceOver on sidebar rows, the Kanban appearance re-render that dynamic colours had made dead.
- **3** Names aligned apart from the prefix (`*_hero_*`, `*_toolbar_search_w`, `*_screen_margin`, `*_pane_min_w`, `*_ui_font`, `*_status_hold/fade`, sidebar and favorites sizes). Values from the Files app where it had one: status text 11 pt, centred, middle truncation, hold 3 s then fade 1 s; sidebar 180; screen margin 12; Tasks' dark due tints in both. Tasks' local literals (sidebar, Favorites bar, reminders window, emoji slot) moved into look.h; its Favorites strip is 28 pt + rule as Notes'.
- **4** Notes: the sidebar is an `NSTableView` with Tasks' delegate shape; width and visibility are saved (`sidebar_width`, `sidebar_visible`; `on_app_config_get_int/set_int` added). `menuNeedsUpdate:`/`clickedRow` menus and no empty selection came with step 2.
- **5** One tool-panel API in both apps (`panel_with_title:…destructive:handler:` whose handler returns a problem, `show_message:…destructive:over:handler:`), the hero strip as a class in both, 11 pt text; `tasks_ui_sheet` is gone (Edit Tag, both date pickers are panels). Edit Tag is Notes' grid with Tasks' one-character emoji slot in both (`on_ui_emoji_field` / `tasks_emoji_field`). The two `tool_panel.m` files are the same code apart from the prefix.
- **6** Full modifier masks and bare identifiers in Tasks' table and main menu; Notes' command field is `tooltip`, Open Database has ⌘O, the toolbar is locked.

Still open:

- **Tasks' sidebar container** (§1 row 2): still hand-built constraints, `TasksSidebarGrip` and `slide:`; not moved to an `NSSplitViewController`. Reason: Compact mode, the day-planner split and the window's least-size arithmetic are tied to those constraints and the probe checks exact window sizes through them; a rewrite needs real drag and resize testing. Notes shows the pattern works with a nested split view, so it is feasible.
- **Command dispatch** (§1 Command table): Tasks still dispatches by enum and owner through the library window; Notes still validates per handler with `on_command_item_update` rather than a state object. Only the data level was aligned. Merging them is best done together with step 7, when the two tables would become one file.
- **Settings window** type and scale (`NSPanel`/11 pt vs `NSWindow`/13 pt), the database health plate, the radio helper.
- **Window size and position** (frame autosave vs config), **autosave** timing and the failed-save close behaviour, **editor placement** (Notes' editors use `on_look_screen_margin` inline; Tasks' `tasks_ui_place_lower_right`), **time format** (24 h vs 12 h, neither localized), **sort direction and persistence**, **list text size and table setup** (row stripes, intercell spacing, header cell, column reordering), **checkbox column**, **sidebar counts setting** (name, default, scope), **file picker** modality, **About panel** credits builder, **tag suggestions** rule, **done strike-through** mechanism.
- **Helpers written twice** (§4): the near-copies are now closer (tool panel, emoji field, sidebar cell, Favorites bar) but still two files each; `on_ui_color` still makes a new colour per call where Tasks caches.
- **7** The shared UI source folder: not started. The files that are now identical apart from the prefix (`tool_panel.[hm]`, the emoji field, the Favorites bar, the sidebar cell) are the first candidates; a prefix scheme (`UI_PREFIX`, or one neutral prefix for shared code) is the decision to make first.
- Unverified by hand: VoiceOver reading of the sidebar rows, the sidebar's one-step divider drag in Notes, and the Tasks date panels' look (the probe does not open them).

## Status (2026-10-16, after the second pass)

The second pass took the "still open" list above, one commit per step per repository (Notes `b412c22`…`c5542fb`, Tasks `96376ec`…`4213ea2`, the new `shared_ui` repository `d47fecd`…`84853f3`). Every repository builds with zero warnings; `shared_ui`'s `make test` and both apps' `make test` and `make ui-check` pass.

Done:

- **7, the shared UI source folder** — a `shared_ui` repository beside the other three, compiled into each app from `SHARED_UI_DIR ?= ../shared_ui` (as `shared_data` is). Prefix scheme: `shared_look_*` constants in a plain-C `shared_look.h`, `shared_ui_*` functions, `Shared*` classes. It holds: the tool panel and hero strip (`SharedToolPanel`, `SharedHero`), the split controller (`SharedSplitController`), the table with select-on-mouse-down and Return-activates (`SharedTable`), the status label, the emoji slot, the notice / confirm / file-picker helpers, the About panel, headings, notes and copy links, cached colours and glyphs, the app icon loader, date and byte formatting, and the command module (below). Each app's `look.h` keeps only what that app alone has; `tool_panel.[hm]` are gone from both. The Favorites bar and the sidebar cell were NOT moved: with the sidebar now a plain table in both apps the "cell" is the standard cell view, and the two Favorites bars differ in what a button carries (Notes' sidebar ref vs Tasks' tag id).
- **Tasks' sidebar container** — a `SharedSplitController` (an `NSSplitViewController`) in both apps; `TasksSidebarGrip` and `slide:` are gone. Width and visibility are saved through each app's config (`sidebar_width`, `sidebar_visible`).
- **Command dispatch** — `shared_commands.[hm]`: Notes' string identifiers, app/window scope and responder-chain delivery, and static handler tables; Tasks' `SharedCommandState` that validation builds from the table, hands to the handler and applies to menu items, toolbar items and buttons alike, the parameter in `representedObject`, and the icon-only bar button. Each app keeps only its table (`src/commands.[hm]`) and installs it at launch. Tasks' enum, owner column and switch statements are gone: the library window walks three handler tables (its own, the sidebar's, the task list's); the app delegate runs its three and forwards the rest. Notes' validate functions adjust the state instead of the item.
- **Settings window** — `NSPanel` utility window in the apps' 11 pt text in both; the database health plate, copy links, headings and notes are shared helpers; Notes' plate shows the tinted health light.
- **Window frame** — Notes saves the library window's frame in its config (as Tasks); **autosave** — one `shared_look_autosave_delay` (0.6 s); Tasks' editor offers "Close Without Saving" when a save fails (as Notes). **Time** — Tasks shows the 24-hour clock (as Notes). **Sort** — Notes' list sorts newest first by default and persists the direction (as Tasks). **Lists** — Tasks' rows use the apps' text size with system stripes and header cells; Notes' checkbox column is 28 pt with a small centred checkbox and strike-through through the attributed string (as Tasks). **Sidebar counts** — one key `sidebar_counts`, default on, in both. **File picker** — one app-modal `shared_ui_pick_path` in both. **About** — one `shared_ui_show_about`. **Tag suggestions** — starts-with before contains, at most `shared_look_tag_suggestions_max` (8), first preselected, in both. **Colours** — `shared_ui_color` caches one dynamic colour per value.

Still open:

- Tasks' sidebar views (All Tasks, Favorites) show no counts; Notes' fixed rows do.
- Intercell spacing and column reordering were left as each app had them; Notes' editors still cascade from the library window while Tasks' Quick Task editor sits in the lower-right corner.
- Tasks' default window size stays in `task_config.c` (its `look.h` is Objective-C and the config is C).
- Unverified by hand: VoiceOver reading of the sidebar rows, the divider drag in both apps' split views, and the look of the Tasks date panels (the probe does not open them).

## Status (2026-10-16, third pass)

Three follow-ups (Notes `d2bb99d`, `a4e4ab3`; Tasks `082942f`, `50b2453`; shared_ui `d3a3c68`…`3970242`); every repository builds clean and passes its tests and probes.

- **Counts on the fixed rows** — Tasks' views (All Tasks, Favorites, 3-Day Forecast) show their open tasks' count at the right, as Notes' fixed rows; the setting hides both.
- **Column fit** — one `shared_ui_fit_columns` for every list in both apps: a fitted column (user-resizable) is as wide as its widest cell text over the first 2000 rows, or its bold header plus the sort indicator; the fill column (autoresizing) takes the rest and gives way last; a pane narrowed under the table places the fill column again (`SharedTable`); a full fit on a navigation or a column shown, widen-only on a content refresh. Tasks' and Notes' private copies are gone.
- **Every note has a tag** — done, then REVERSED the same day (Notes `cec5f39`, Tasks `c7ea65e`, shared_data `1fe11e8`): neither app has a default tag. Notes has one New Note button: an empty note, caret on the title line, with the selected tag or — in a view — no tag; Quick Note is gone. Tasks' New Task gives the selected tag or none, Quick Task none. An untagged note or task is listed under All Notes / All Tasks alone. The shared schema went to 201: the trigger that kept a live task's last tag is dropped (a migration step from 200, after the usual backup), the integrity check no longer flags an untagged task, and Tasks' editor lets the last tag go. Both apps must be built and installed from the same `shared_data`.

- **Favorites in your order** (2026-10-17; Notes, Tasks, shared_ui) — the Favorites bars' buttons are one class, `SharedFavoriteButton` in shared_ui: lit while selected, a press that moves under 4 pt is a click, further is a drag along the strip that slides the others aside and reports the new row; each app saves it under its own `favorites_order` config key (tag ids), read back through `shared_order` (plain C, moved out of Tasks' `task_order.c` so the rule exists once; new favorites join at the end, by name). Edit Tag's emoji slot opens the emoji picker on a click again: the panel focuses the slot, so the click went to the window's field editor and never to the slot's `mouseDown:`; the slot now edits in its own field editor (`SharedEmojiEditor`, kept on the field, since a control holds its editor unretained), whose `mouseDown:` opens the picker. A gesture recognizer on the slot was tried first and never saw the click: the editor's tracking loop takes the release.

Still open: intercell spacing and column reordering differ; Notes' editors cascade while Tasks' Quick Task sits lower-right; Tasks' default window size stays in `task_config.c`; unverified by hand: VoiceOver on sidebar rows, the split-view divider drag, the Tasks date panels. The Tasks probe's slide and status-fade checks are timing-sensitive on a busy machine (they fail singly on some runs and pass on a rerun).
