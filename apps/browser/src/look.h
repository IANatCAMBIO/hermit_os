/* ===========================================================================
 * look.h — every size, spacing and timing of Browser, in one place
 *
 * What the Hermit OS apps share — the text size, status bars, tool panels,
 * the sidebar — is in shared_look.h (shared_ui), under its names.  Colours
 * are the system's.
 * =========================================================================== */

#ifndef BROWSER_LOOK_H
#define BROWSER_LOOK_H

/* ── Browser windows ──────────────────────────────────────────────────────── */

static const double browser_look_window_w       = 1100.0;  /* a new window, until resized */
static const double browser_look_window_h       = 760.0;
static const double browser_look_window_min_w   = 480.0;
static const double browser_look_window_min_h   = 300.0;
static const double browser_look_address_min_w  = 240.0;   /* the address field in the toolbar ... */
static const double browser_look_address_max_w  = 1600.0;  /* ... stretches up to this              */
static const double browser_look_address_h      = 24.0;    /* its box's height, as Files' path field */
static const double browser_look_address_font   = 11.0;    /* monospaced, as Files' path field       */
static const double browser_look_field_pad      = 6.0;     /* the field's edge to the glyph inside it: the lock at the left, the star at the right */
static const double browser_look_field_gap      = 2.0;     /* a glyph's box to the text              */
static const double browser_look_lock_w         = 18.0;    /* the lock glyph's box (the open lock is the wider, 18 pt at the glyph size) */
static const double browser_look_star_w         = 16.0;    /* the bookmark star's box                */
static const double browser_look_glyph_font     = 14.0;    /* the point size of both glyphs; the star is Files' ☆/★ in the system font */
static const double browser_look_cert_w         = 620.0;   /* Connection Info's chain tree and details */
static const double browser_look_cert_h         = 240.0;   /* the details                            */
static const double browser_look_conn_tree_h    = 84.0;    /* the chain tree above them: four rows   */
static const double browser_look_conn_row_h     = 18.0;    /* one of its rows                        */
static const double browser_look_conn_host_font = 13.0;    /* the host in bold at the top            */
static const double browser_look_conn_line_gap  = 2.0;     /* between the key: value lines under the host */
static const double browser_look_tls_probe_s    = 5.0;     /* how long the TLS handshake may take   */
static const double browser_look_bookmarks_bar_h = 28.0;   /* the bookmarks bar, as Files' (AppKit may give the accessory more) */
static const double browser_look_bookmarks_bar_pad = 8.0;  /* before its first button                */
static const double browser_look_bookmarks_bar_gap = 4.0;  /* between its buttons                    */
static const double browser_look_bookmarks_bar_arrow_w = 24.0; /* the "more to the right" arrow's strip */
static const double browser_look_bookmarks_bar_wheel_step = 24.0; /* points per notch of a mouse wheel  */
static const double browser_look_bookmarks_bar_menu_pad = 5.0; /* a menu's glass above its first item (measured, macOS 26) */
static const double browser_look_favicon        = 16.0;    /* a site's icon in tabs, bars and lists  */
static const double browser_look_favicon_store  = 32.0;    /* the pixels kept on disk per icon       */
static const int    browser_look_favicon_cache  = 512;     /* icons (and known misses) kept in memory */
static const int    browser_look_favicon_parallel = 6;     /* hosts a Fetch Missing Icons fetches at once */
static const double browser_look_favicon_timeout  = 10.0;  /* seconds a page or icon download may take */
static const long   browser_look_favicon_page_bytes = 256 * 1024; /* of a page's HTML scanned for icon links */
static const double browser_look_find_bar_h     = 30.0;    /* the Find bar                          */
static const double browser_look_find_field_w   = 260.0;
static const double browser_look_find_pad       = 8.0;
static const double browser_look_zoom_step      = 10.0;    /* percent per Zoom In / Zoom Out        */
static const double browser_look_zoom_min       = 30.0;
static const double browser_look_zoom_max       = 300.0;

/* ── MacPass's suggestions under a sign-in field ──────────────────────────── */

static const unsigned long browser_look_macpass_rows = 6;  /* entries shown, at most                */
static const double browser_look_macpass_max_w  = 420.0;   /* a row, before its text is cut         */
static const double browser_look_macpass_pad    = 8.0;     /* around the rows ...                   */
static const double browser_look_macpass_gap    = 6.0;     /* ... and between them                  */
static const double browser_look_macpass_radius = 8.0;
static const double browser_look_macpass_drop   = 4.0;     /* from the field to the panel           */

/* ── The Library window ───────────────────────────────────────────────────── */

static const double browser_look_library_w      = 820.0;
static const double browser_look_library_h      = 520.0;
static const double browser_look_library_min_w  = 560.0;
static const double browser_look_library_min_h  = 300.0;
static const double browser_look_library_indent = 14.0;   /* a sidebar folder, per level of nesting */
static const double browser_look_library_disclosure = 13.0; /* the folding triangle before a folder with folders in it: AppKit's disclosure button */
static const double browser_look_library_title_min = 160.0; /* the Title column's floor against a long Address */
static const double browser_look_library_column_min = 60.0; /* the other columns' floor (the date's is its widest date) */
static const long   browser_look_history_rows   = 2000;    /* rows the History list shows at most   */
static const long   browser_look_history_menu   = 20;      /* pages in the History menu             */
static const long   browser_look_nav_menu       = 20;      /* pages in Back's or Forward's press-and-hold menu */

/* ── Settings ─────────────────────────────────────────────────────────────── */

static const double browser_look_settings_w     = 560.0;   /* the window's width at its narrowest   */
static const double browser_look_settings_margin = 20.0;
/* The row of sections under Settings' title, measured from Mail's: a tile
 * icon over a label, the chosen one and the one under the mouse on a
 * rounded highlight. */
static const double browser_look_settings_icon  = 30.0;    /* a section's tile icon                 */
static const double browser_look_settings_icon_pt = 17.0;  /* its symbol's point size               */
static const double browser_look_settings_icon_r  = 7.0;   /* the tile's corner radius              */
static const double browser_look_settings_tab_gap = 5.0;   /* between the tile and its label        */
static const double browser_look_settings_tab_pad_x = 8.0; /* the highlight beyond the content ...  */
static const double browser_look_settings_tab_pad_top = 5.0;
static const double browser_look_settings_tab_pad_bottom = 3.0;
static const double browser_look_settings_tab_r = 8.0;     /* the highlight's corner radius         */
static const double browser_look_settings_tabs_gap = 4.0;  /* between neighbouring sections         */
static const double browser_look_settings_bar_pad = 6.0;   /* above and below the row               */
static const double browser_look_settings_table_h = 160.0; /* a table's height at its shortest; a taller window gives it more */
static const double browser_look_settings_field_w = 360.0;
static const double browser_look_settings_button_col_w = 150.0; /* Settings ▸ Toolbar's Button column; What it does takes the rest */

/* ── Tabs ─────────────────────────────────────────────────────────────────── */

static const double browser_look_keeper_w = 100.0;   /* the blank tab that holds the bar open while two tabs sort (run_sort_tabs) */

/* ── Downloads ────────────────────────────────────────────────────────────── */

static const int    browser_look_downloads_keep   = 20;    /* downloads remembered (downloads.h)    */
static const double browser_look_downloads_w      = 360.0; /* the Downloads popover's content width */
static const double browser_look_downloads_row_gap = 8.0;  /* between its rows                      */
static const double browser_look_downloads_line_gap = 1.0; /* a row's name over its date and size   */
static const double browser_look_downloads_name_grow = 2.0; /* a row's name: this much over the apps' text size */
static const double browser_look_downloads_footer_gap = 14.0; /* above its footer links               */

/* ── The content blocker's popover (blocker_popover.h) ───────────────────── */

static const double browser_look_blocker_w      = 300.0;   /* the shield popover's content width    */
static const double browser_look_blocker_list_h = 180.0;   /* its item list scrolls past this       */
static const double browser_look_blocker_gap    = 8.0;     /* between its lines                     */
static const double browser_look_blocker_section_gap = 14.0; /* after the site switch, the items, the busy note, and between the items' host groups */
static const double browser_look_blocker_row_gap = 6.0;    /* between the items' rows; a host's group ends with section_gap */
static const double browser_look_blocker_check_gap = 4.0;  /* an item's checkbox to its path        */
static const double browser_look_blocker_report_s = 0.25;  /* blocks are told to the shield and popover at most this often */
static const double browser_look_picker_border  = 2.0;     /* the element picker's outline on the page, CSS px */

/* ── Content blocking ─────────────────────────────────────────────────────── */

static const double browser_look_filter_max_age = 4.0 * 24.0 * 60.0 * 60.0;  /* refresh a list older than this */
static const double browser_look_filter_timeout = 60.0;    /* one download                          */

/* ── Automation (control.h) ───────────────────────────────────────────────── */

static const double browser_look_control_load_s   = 30.0;   /* a navigation may take this long before a command answers without it */
static const double browser_look_control_settle_s = 0.25;   /* a loaded page's title is given this long to arrive ... */
static const int    browser_look_control_settle_looks = 5;  /* ... looked for this many times                       */
static const double browser_look_control_read_s   = 10.0;   /* a request must arrive whole within this  */
static const long   browser_look_control_max_body = 16L * 1024 * 1024;   /* the largest request accepted */
static const long   browser_look_control_outline  = 200000; /* characters of a page outline, at most   */
static const int    browser_look_console_keep     = 500;    /* console lines kept per tab              */

/* ── Timings ──────────────────────────────────────────────────────────────── */

static const double browser_look_poll_s         = 1.0;     /* the shared database poll (SHARED_DB_POLL_SECONDS) */
static const double browser_look_title_write_s  = 1.0;     /* a page's title settles this long before history takes it */

#endif /* BROWSER_LOOK_H */
