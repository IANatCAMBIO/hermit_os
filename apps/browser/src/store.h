/*
 * store — Browser's data in the shared Hermit OS database (shared_db.h):
 * bookmarks, history, per-site choices and autofill in the browser_* tables
 * (since schema 211), its settings as browser_* keys of shared_settings.  The schema,
 * the stamps, WAL, the location and the backups are the shared module's;
 * this is the one place Browser spells its SQL.
 *
 * Plain C.  One store belongs to ONE thread (its connection does).  Every
 * function returning int returns 0 on success and -1 on failure unless its
 * comment says otherwise; `err` is an optional out-parameter that receives
 * a malloc'd message on failure.  Every string handed out is malloc'd.
 */

#ifndef BROWSER_STORE_H
#define BROWSER_STORE_H

#include "shared_db.h"

#include <stddef.h>
#include <stdint.h>
#include <time.h>

/* ── Settings keys (shared_settings) ───────────────────────────────────── */

#define BROWSER_SETTING_HOME        "browser_home"         /* the home page URL           */
#define BROWSER_SETTING_SEARCH      "browser_search"       /* a search engine id (url_input.h) */
#define BROWSER_SETTING_SEARCH_CUSTOM "browser_search_custom" /* the query URL, with {query}, when the id is "custom" */
#define BROWSER_SETTING_ADBLOCK     "browser_adblock"      /* "1" / "0": block ads        */
#define BROWSER_SETTING_LISTS       "browser_lists"        /* enabled filter list ids, ','-separated; unset = the defaults */
#define BROWSER_SETTING_LISTS_CUSTOM "browser_lists_custom" /* the user's own lists, one per line: "ident\ttitle\turl" */
#define BROWSER_SETTING_LISTS_CHECK "browser_lists_check"  /* "1" / "0": look for newer filter lists at launch (default 1) */
#define BROWSER_SETTING_LISTS_AUTO  "browser_lists_auto"   /* "1" / "0": install newer lists found at launch without asking (default 0) */
#define BROWSER_SETTING_PLUGINS_OFF "browser_plugins_off"  /* disabled plugin names, ','-separated */
#define BROWSER_SETTING_WINDOW      "browser_window"       /* "w,h": the last window size */
#define BROWSER_SETTING_AUTOFILL    "browser_autofill"     /* "1" / "0": offer to fill forms */
#define BROWSER_SETTING_VAULT     "browser_vault"      /* "1" / "0": fill sign-in forms from Vault (vault.h) */
#define BROWSER_SETTING_BOOKMARKS_BAR "browser_bookmarks_bar" /* "1" / "0": the bar under the toolbar */
#define BROWSER_SETTING_URL_IN_TITLE "browser_url_in_title"  /* "1" / "0": the page's address after its title in the title bar */
#define BROWSER_SETTING_BACK_CACHE  "browser_back_cache"    /* "1" / "0": keep the page left suspended so Back is instant */
#define BROWSER_SETTING_CONNECT_EARLY "browser_connect_early" /* "1" / "0": connect to a link's site while the mouse rests on it */
#define BROWSER_SETTING_LINK_PREFETCH "browser_link_prefetch" /* "1" / "0": fetch what a page's <link rel=prefetch> names */
#define BROWSER_SETTING_SPECULATION "browser_speculation"   /* "1" / "0": fetch what a page's speculation rules name */
#define BROWSER_SETTING_REDIRECTS   "browser_redirects"     /* "1" / "0": ask before a page with ads sends the tab elsewhere (default 1) */
#define BROWSER_SETTING_REDIRECT_SITES "browser_redirect_sites" /* the remembered answers, ','-separated: "+host" may, "-host" may not */
#define BROWSER_SETTING_USER_AGENT  "browser_user_agent"    /* a browser_user_agent id: whom sites see (user_agent.h) */
#define BROWSER_SETTING_USER_AGENT_CUSTOM "browser_user_agent_custom" /* the string sent when the id is "custom" */
#define BROWSER_SETTING_TOOLBAR     "browser_toolbar"       /* the toolbar buttons shown, command ids ','-separated; unset = the defaults (browser_toolbar_buttons) */
#define BROWSER_SETTING_CONTROL     "browser_control"       /* "1" / "0": answer automation on the control socket (control.h) */

#define BROWSER_HOME_DEFAULT   "https://duckduckgo.com/"
#define BROWSER_SEARCH_DEFAULT "duckduckgo"

/* ── The store ──────────────────────────────────────────────────────────── */

typedef struct browser_store browser_store;

/*
 * browser_store_open — open the shared database at its resolved location
 * (shared_db_path): the app's MAIN connection.  The app never creates the
 * file: Hermit OS Database Manager owns it, as for Notes and Tasks, so a
 * missing file is refused with a message saying so.  The seed tool and
 * the tests, which work on a sandbox of their own, pass `create`.  The
 * top-level BROWSER_BOOKMARKS_TOOLBAR folder is made if it is missing,
 * so the bar's folder is always there to file into.  The revision of
 * Browser's data as opened is remembered, so browser_store_changed
 * reports only later movements.
 *
 * Inputs:
 *   create — 1 to create a missing file (shared_db_open), 0 to refuse one
 *            (shared_db_open_existing)
 *   err    — optional error out-param (the shared module's words).
 *
 * Output:
 *   the store (close with browser_store_close), or NULL.
 */
browser_store *browser_store_open(int create, char **err);

/*
 * browser_store_close — close the connection and free the store.
 *
 * Inputs:
 *   s — the store, or NULL (ignored).
 */
void browser_store_close(browser_store *s);

/*
 * browser_store_db — the underlying shared connection, for what this
 * module does not wrap (the backup policy, checks).
 *
 * Inputs:
 *   s — the store.
 *
 * Output:
 *   the connection (owned by the store).
 */
shared_db *browser_store_db(browser_store *s);

/*
 * browser_store_changed — did another writer change Browser's data since
 * the last call (or since the store was opened)?  Polled every
 * SHARED_DB_POLL_SECONDS and when the app becomes active; the store's own
 * writes are not reported.
 *
 * Inputs:
 *   s — the store.
 *
 * Output:
 *   1 when the browser revision moved by someone else, 0 when not, -1 on a
 *   database error (treated as "changed" by callers that refresh).
 */
int browser_store_changed(browser_store *s);

/*
 * browser_store_batch_begin — open one transaction for many writes (an
 * import): until browser_store_batch_end, every write below joins it
 * instead of committing on its own, and the change poll sees one
 * revision.  Not nestable.
 *
 * Inputs:
 *   s   — the store.
 *   err — optional error out-param.
 */
int browser_store_batch_begin(browser_store *s, char **err);

/*
 * browser_store_batch_end — commit (or roll back) the batch.
 *
 * Inputs:
 *   s      — the store.
 *   commit — 1 to commit, 0 to roll everything back.
 *   err    — optional error out-param.
 */
int browser_store_batch_end(browser_store *s, int commit, char **err);

/* ── Bookmarks ──────────────────────────────────────────────────────────── */

/* One row of the bookmark tree: a bookmark, or a folder when url is ''.
 * Every row names the folder it is in; 0 = the top level.                 */
typedef struct {
    int64_t id;
    char   *title;
    char   *url;           /* '' = this row is a folder                      */
    int64_t parent_id;     /* the folder it is in; 0 = the top level         */
    int64_t position;      /* its place among its siblings                   */
    int64_t created_at;    /* unix seconds                                   */
} browser_bookmark;

typedef struct {
    browser_bookmark *items;
    size_t            count;
} browser_bookmark_list;

/*
 * browser_bookmark_is_folder — is a row a folder (no URL)?
 */
static inline int
browser_bookmark_is_folder(const browser_bookmark *b)
{
    return b->url[0] == '\0';
}

/* Folders nest to any depth.  The bookmarks bar shows the one top-level
 * folder titled BROWSER_BOOKMARKS_TOOLBAR (its bookmarks as buttons, its
 * folders as drop-downs); everything else is in the Bookmarks menu and the
 * Library only.  Where a folder is written or read as text (the Add
 * Bookmark panel, the Library's Folder column), it is its path: the titles
 * from the top level down, joined by BROWSER_FOLDER_SEP. */
#define BROWSER_FOLDER_SEP        " / "
#define BROWSER_BOOKMARKS_TOOLBAR "Bookmarks Toolbar"

/*
 * browser_store_bookmarks — every row of the tree in outline order: the
 * top level's rows in position order, each folder followed at once by its
 * contents, in theirs, folders within likewise; or, with `search`, the
 * rows whose title or URL contains it (case-insensitively), in the same
 * order.
 *
 * Inputs:
 *   s      — the store.
 *   search — text to match, or NULL / "" for all.
 *   out    — out: the list; always initialised, free with
 *            browser_bookmark_list_free.
 *   err    — optional error out-param.
 *
 * Output:
 *   0 on success, -1 on error.
 */
int browser_store_bookmarks(browser_store *s, const char *search,
                            browser_bookmark_list *out, char **err);

/*
 * browser_bookmark_list_free — release a list's rows (safe on an empty one).
 */
void browser_bookmark_list_free(browser_bookmark_list *list);

/*
 * browser_bookmark_list_find — a row of a list by id.
 *
 * Inputs:
 *   list — the list
 *   id   — the row's id
 *
 * Output:
 *   the row, or NULL.
 */
const browser_bookmark *browser_bookmark_list_find(const browser_bookmark_list *list, int64_t id);

/*
 * browser_bookmark_list_path — a folder's path in a list: the titles from
 * the top level down to it, BROWSER_FOLDER_SEP apart.
 *
 * Inputs:
 *   list — the list, holding the folder and its parents
 *   id   — the folder's id; 0 is the top level
 *
 * Output:
 *   malloc'd path ('' for the top level or an id not in the list).
 */
char *browser_bookmark_list_path(const browser_bookmark_list *list, int64_t id);

/*
 * browser_store_bookmark_add — add a bookmark at the end of a folder.
 *
 * Inputs:
 *   s      — the store.
 *   title  — the title ("" allowed).
 *   url    — the URL; must not be blank.
 *   parent — the folder's id, or 0 for the top level; must be a folder.
 *   now    — created_at.
 *   err    — optional error out-param.
 *
 * Output:
 *   the new id, or -1 on error.
 */
int64_t browser_store_bookmark_add(browser_store *s, const char *title, const char *url,
                                   int64_t parent, time_t now, char **err);

/*
 * browser_store_folder_add — add a folder at the end of a folder.
 *
 * Inputs:
 *   s      — the store.
 *   title  — the folder's name; must not be blank.
 *   parent — the folder's id, or 0 for the top level; must be a folder.
 *   now    — created_at.
 *   err    — optional error out-param.
 *
 * Output:
 *   the new id, or -1 on error.
 */
int64_t browser_store_folder_add(browser_store *s, const char *title, int64_t parent, time_t now, char **err);

/*
 * browser_store_folder_find — the folder of a title directly inside a
 * folder.
 *
 * Inputs:
 *   s      — the store.
 *   title  — the folder's name.
 *   parent — the folder it is in, 0 for the top level.
 *   id     — out: the folder's id when found.
 *   err    — optional error out-param.
 *
 * Output:
 *   1 when found, 0 when not, -1 on error.
 */
int browser_store_folder_find(browser_store *s, const char *title, int64_t parent, int64_t *id, char **err);

/*
 * browser_store_folder_resolve — the folder at the end of a chain of
 * names from the top level down, making each level that is missing when
 * asked to.
 *
 * Inputs:
 *   s      — the store.
 *   names  — the folder titles, top level first.
 *   count  — how many; 0 is the top level.
 *   create — make missing levels (else a missing one is "not found").
 *   id     — out: the folder's id (0 for the top level).
 *   err    — optional error out-param.
 *
 * Output:
 *   1 when found or made, 0 when a level is missing, -1 on error.
 */
int browser_store_folder_resolve(browser_store *s, const char *const *names, size_t count, int create,
                                 int64_t *id, char **err);

/*
 * browser_store_folder_by_path — browser_store_folder_resolve for a path
 * written as text ("Work / Clients": Clients inside Work at the top level;
 * levels are trimmed, blank ones skipped).
 *
 * Inputs:
 *   s      — the store.
 *   path   — the path; "" is the top level.
 *   create — make missing levels (else a missing one is "not found").
 *   id     — out: the folder's id (0 for the top level).
 *   err    — optional error out-param.
 *
 * Output:
 *   1 when found or made, 0 when a level is missing, -1 on error.
 */
int browser_store_folder_by_path(browser_store *s, const char *path, int create, int64_t *id, char **err);

/*
 * browser_store_bookmark_update — change a row's title and, for a
 * bookmark, its URL (a folder's stays '').
 *
 * Inputs:
 *   s     — the store.
 *   id    — the row.
 *   title — the new title.
 *   url   — the new URL for a bookmark (not blank); ignored for a folder.
 *   err   — optional error out-param.
 *
 * Output:
 *   0 on success, -1 on error.
 */
int browser_store_bookmark_update(browser_store *s, int64_t id, const char *title,
                                  const char *url, char **err);

/*
 * browser_store_bookmark_move — file a row (a bookmark or a whole folder)
 * in a folder at a place among its rows: before one of them, or last.
 * The folder's rows are renumbered 0, 1, 2… afterwards, so positions stay
 * unique (the bookmarks bar and the menus show a folder in position
 * order).  A folder is never moved into itself or a folder inside it.
 *
 * Inputs:
 *   s      — the store.
 *   id     — the row.
 *   parent — the folder to move it to, 0 for the top level; must be a folder.
 *   before — the row in that folder to place it before; 0 for last.
 *   err    — optional error out-param.
 *
 * Output:
 *   0 on success, -1 on error (an impossible move is one, as is a
 *   `before` that is not in `parent`).
 */
int browser_store_bookmark_move(browser_store *s, int64_t id, int64_t parent, int64_t before, char **err);

/*
 * browser_store_bookmark_remove — delete a row; a folder goes with
 * everything in it.
 *
 * Inputs:
 *   s   — the store.
 *   id  — the row.
 *   err — optional error out-param.
 *
 * Output:
 *   0 on success, -1 on error.
 */
int browser_store_bookmark_remove(browser_store *s, int64_t id, char **err);

/*
 * browser_store_bookmark_find — is a URL bookmarked?
 *
 * Inputs:
 *   s   — the store.
 *   url — the URL, exactly as stored.
 *   id  — out: the bookmark's id when found.
 *   err — optional error out-param.
 *
 * Output:
 *   1 when found, 0 when not, -1 on error.
 */
int browser_store_bookmark_find(browser_store *s, const char *url, int64_t *id, char **err);

/* ── History ────────────────────────────────────────────────────────────── */

typedef struct {
    int64_t id;
    char   *url;
    char   *title;
    int64_t visits;
    int64_t first_visit;   /* unix seconds                                   */
    int64_t last_visit;
} browser_visit;

typedef struct {
    browser_visit *items;
    size_t         count;
} browser_visit_list;

/*
 * browser_store_history — the most recently visited pages, newest first;
 * or those whose URL or title contains `search` (case-insensitively).
 *
 * Inputs:
 *   s      — the store.
 *   search — text to match, or NULL / "" for all.
 *   limit  — at most this many rows (0 = no limit).
 *   out    — out: the list; always initialised, free with
 *            browser_visit_list_free.
 *   err    — optional error out-param.
 */
int browser_store_history(browser_store *s, const char *search, size_t limit,
                          browser_visit_list *out, char **err);

/*
 * browser_visit_list_free — free a list and reset it to empty.
 *
 * Inputs:
 *   list — the list, or NULL (ignored).
 */
void browser_visit_list_free(browser_visit_list *list);

/*
 * browser_store_history_record — a page was visited: its row is made, or
 * its visit count and last visit moved on.  The title is kept when the
 * page has none yet (browser_store_history_title sets it once known).
 *
 * Inputs:
 *   s     — the store.
 *   url   — the page, not blank.
 *   title — its title, or NULL / '' for unknown yet.
 *   now   — the time of the visit.
 *   err   — optional error out-param.
 */
int browser_store_history_record(browser_store *s, const char *url, const char *title,
                                 time_t now, char **err);

/*
 * browser_store_history_import — a page's whole record from another
 * browser: merged into an existing row (visits added, first and last
 * visit widened, a missing title filled), or made.
 *
 * Inputs:
 *   s      — the store.
 *   url    — the page, not blank.
 *   title  — its title, or NULL / ''.
 *   visits — how many times it was visited, at least 1.
 *   first  — the first visit, unix seconds.
 *   last   — the last visit.
 *   err    — optional error out-param.
 */
int browser_store_history_import(browser_store *s, const char *url, const char *title, int64_t visits,
                                 time_t first, time_t last, char **err);

/*
 * browser_store_history_title — the page's title became known (WebKit
 * reports it after the navigation commits).
 *
 * Inputs:
 *   s     — the store.
 *   url   — the page.
 *   title — the title; nothing happens for NULL or ''.
 *   err   — optional error out-param.
 */
int browser_store_history_title(browser_store *s, const char *url, const char *title, char **err);

/*
 * browser_store_history_remove — forget one page.
 *
 * Inputs:
 *   s, id — the store and the history row.
 *   err   — optional error out-param.
 */
int browser_store_history_remove(browser_store *s, int64_t id, char **err);

/*
 * browser_store_history_clear — forget every page last visited at or after
 * `since` (0 = everything).
 *
 * Inputs:
 *   s     — the store.
 *   since — unix seconds.
 *   err   — optional error out-param.
 */
int browser_store_history_clear(browser_store *s, time_t since, char **err);

/*
 * browser_store_history_complete — the address bar's completion: the most
 * visited URL that begins with `prefix` after its scheme and any "www."
 * (so "exam" completes to "https://example.com/" and "https://exam" too).
 *
 * Inputs:
 *   s      — the store.
 *   prefix — what was typed, at least one character.
 *   url    — out: the URL when one matches, else NULL.
 *   err    — optional error out-param.
 *
 * Output:
 *   1 when a URL was found, 0 when none, -1 on error.
 */
int browser_store_history_complete(browser_store *s, const char *prefix, char **url, char **err);

/* ── Autofill: addresses and cards ──────────────────────────────────────── */

/* One saved address (browser_address).  Every string is malloc'd in a row
 * the store hands out; a row the caller builds may point anywhere.        */
typedef struct {
    int64_t id;
    char   *given_name;
    char   *family_name;
    char   *organization;
    char   *street;        /* the street address, lines separated by '\n'      */
    char   *city;
    char   *region;        /* state, province, county                          */
    char   *postal_code;
    char   *country;
    char   *email;
    char   *phone;
    int64_t created_at;
} browser_address;

typedef struct {
    browser_address *items;
    size_t           count;
} browser_address_list;

/*
 * browser_store_addresses — every saved address, oldest first.
 *
 * Inputs:
 *   s   — the store.
 *   out — out: the list; always initialised, free with
 *         browser_address_list_free.
 *   err — optional error out-param.
 */
int browser_store_addresses(browser_store *s, browser_address_list *out, char **err);

/*
 * browser_address_list_free — free a list and reset it to empty.
 *
 * Inputs:
 *   list — the list, or NULL (ignored).
 */
void browser_address_list_free(browser_address_list *list);

/*
 * browser_store_address_add — save an address.  NULL strings count as ''.
 * At least one of the name, street, email and phone must be given.
 *
 * Inputs:
 *   s   — the store.
 *   a   — the address (id ignored; created_at used as given).
 *   err — optional error out-param.
 *
 * Output:
 *   the new row's id, or -1.
 */
int64_t browser_store_address_add(browser_store *s, const browser_address *a, char **err);

/*
 * browser_store_address_update — change a saved address (every column).
 *
 * Inputs:
 *   s   — the store.
 *   a   — the address, with the id of the row to change.
 *   err — optional error out-param.
 */
int browser_store_address_update(browser_store *s, const browser_address *a, char **err);

/*
 * browser_store_address_remove — forget an address.
 *
 * Inputs:
 *   s, id — the store and the row.
 *   err   — optional error out-param.
 */
int browser_store_address_remove(browser_store *s, int64_t id, char **err);

/* One payment card (browser_card).  The NUMBER is not here: the store
 * never sees it (autofill.h keeps it in the Keychain under the id).      */
typedef struct {
    int64_t id;
    char   *holder;        /* the name on the card                             */
    char   *last4;         /* its last four digits                             */
    int     exp_month;     /* 1-12                                             */
    int     exp_year;      /* four digits                                      */
    int64_t created_at;
} browser_card;

typedef struct {
    browser_card *items;
    size_t        count;
} browser_card_list;

/*
 * browser_store_cards — every card, oldest first.
 *
 * Inputs:
 *   s   — the store.
 *   out — out: the list; always initialised, free with
 *         browser_card_list_free.
 *   err — optional error out-param.
 */
int browser_store_cards(browser_store *s, browser_card_list *out, char **err);

/*
 * browser_card_list_free — free a list and reset it to empty.
 *
 * Inputs:
 *   list — the list, or NULL (ignored).
 */
void browser_card_list_free(browser_card_list *list);

/*
 * browser_store_card_add — record a card (holder, last four digits,
 * expiry).  last4 must be four digits, the month 1-12, the year four
 * digits.
 *
 * Inputs:
 *   s   — the store.
 *   c   — the card (id ignored).
 *   err — optional error out-param.
 *
 * Output:
 *   the new row's id, or -1.
 */
int64_t browser_store_card_add(browser_store *s, const browser_card *c, char **err);

/*
 * browser_store_card_update — change a card's record.
 *
 * Inputs:
 *   s   — the store.
 *   c   — the card, with the id of the row to change.
 *   err — optional error out-param.
 */
int browser_store_card_update(browser_store *s, const browser_card *c, char **err);

/*
 * browser_store_card_remove — forget a card's record (the caller removes
 * the number from the Keychain).
 *
 * Inputs:
 *   s, id — the store and the row.
 *   err   — optional error out-param.
 */
int browser_store_card_remove(browser_store *s, int64_t id, char **err);

/* ── Sites ──────────────────────────────────────────────────────────────── */

/*
 * browser_store_site_block_ads — are ads blocked on this host?  The
 * default, with no row, is yes.
 *
 * Inputs:
 *   s     — the store.
 *   host  — the host, lower case.
 *   block — out: 1 or 0.
 *   err   — optional error out-param.
 */
int browser_store_site_block_ads(browser_store *s, const char *host, int *block, char **err);

/*
 * browser_store_site_set_block_ads — allow or block ads on a host.  A row
 * that is back at every default is removed.
 *
 * Inputs:
 *   s     — the store.
 *   host  — the host, lower case, not blank.
 *   block — 1 to block, 0 to allow.
 *   err   — optional error out-param.
 */
int browser_store_site_set_block_ads(browser_store *s, const char *host, int block, char **err);

/*
 * browser_store_site_zoom — the page zoom for a host, percent (100 with no
 * row).
 *
 * Inputs:
 *   s    — the store.
 *   host — the host, lower case.
 *   zoom — out: the percentage.
 *   err  — optional error out-param.
 */
int browser_store_site_zoom(browser_store *s, const char *host, int *zoom, char **err);

/*
 * browser_store_site_set_zoom — remember the page zoom for a host.  A row
 * that is back at every default is removed.
 *
 * Inputs:
 *   s    — the store.
 *   host — the host, lower case, not blank.
 *   zoom — the percentage.
 *   err  — optional error out-param.
 */
int browser_store_site_set_zoom(browser_store *s, const char *host, int zoom, char **err);

/* What a site may use (a browser_site column since schema 211).  Each
 * site's choice is SHARED_DB_SITE_DEFAULT (follow the default for every
 * site), _ASK, _ALLOW or _DENY; the default for every site is a setting,
 * "ask", "allow" or "deny" (browser_store_permission_default).            */
typedef enum {
    BROWSER_PERMISSION_CAMERA,
    BROWSER_PERMISSION_MICROPHONE,
    BROWSER_PERMISSION_SCREEN,       /* screen sharing (getDisplayMedia)     */
    BROWSER_PERMISSION_POPUPS,       /* windows a page opens without a click */
    BROWSER_PERMISSION_COUNT
} browser_permission;

/*
 * browser_store_site_permission — a site's own choice for a permission.
 *
 * Inputs:
 *   s     — the store.
 *   host  — the host, lower case.
 *   p     — the permission.
 *   value — out: SHARED_DB_SITE_DEFAULT with no choice (or no row),
 *           else _ASK, _ALLOW or _DENY.
 *   err   — optional error out-param.
 */
int browser_store_site_permission(browser_store *s, const char *host, browser_permission p, int *value, char **err);

/*
 * browser_store_site_set_permission — set a site's choice for a
 * permission; SHARED_DB_SITE_DEFAULT forgets it.  A row that is back at
 * every default is removed.
 *
 * Inputs:
 *   s     — the store.
 *   host  — the host, lower case, not blank.
 *   p     — the permission.
 *   value — SHARED_DB_SITE_DEFAULT, _ASK, _ALLOW or _DENY.
 *   err   — optional error out-param.
 */
int browser_store_site_set_permission(browser_store *s, const char *host, browser_permission p, int value, char **err);

/*
 * browser_store_permission_default — what a site with no choice of its
 * own gets: the permission's setting, or ask (deny for pop-ups) when
 * unset.
 *
 * Inputs:
 *   s — the store.
 *   p — the permission.
 *
 * Output:
 *   SHARED_DB_SITE_ASK, _ALLOW or _DENY.
 */
int browser_store_permission_default(browser_store *s, browser_permission p);

/*
 * browser_store_set_permission_default — set what sites with no choice of
 * their own get.
 *
 * Inputs:
 *   s     — the store.
 *   p     — the permission.
 *   value — SHARED_DB_SITE_ASK, _ALLOW or _DENY.
 *   err   — optional error out-param.
 */
int browser_store_set_permission_default(browser_store *s, browser_permission p, int value, char **err);

/*
 * browser_store_permission — what a site gets for a permission: its own
 * choice, else the default for every site.  A failed read counts as ask.
 *
 * Inputs:
 *   s    — the store.
 *   host — the host, lower case.
 *   p    — the permission.
 *
 * Output:
 *   SHARED_DB_SITE_ASK, _ALLOW or _DENY.
 */
int browser_store_permission(browser_store *s, const char *host, browser_permission p);

/* One browser_site row: every choice made for a host.                     */
typedef struct {
    char *host;
    int   block_ads;                               /* 1 = ads blocked (the default) */
    int   zoom;                                    /* percent, 100 = the default    */
    int   permissions[BROWSER_PERMISSION_COUNT];   /* SHARED_DB_SITE_*              */
} browser_site;

typedef struct {
    browser_site *items;
    size_t        count;
} browser_site_list;

/*
 * browser_store_sites — every site with a choice of its own, A to Z.
 *
 * Inputs:
 *   s   — the store.
 *   out — out: the list; always initialised, free with
 *         browser_site_list_free.
 *   err — optional error out-param.
 */
int browser_store_sites(browser_store *s, browser_site_list *out, char **err);

/*
 * browser_site_list_free — free a list and reset it to empty.
 *
 * Inputs:
 *   list — the list, or NULL (ignored).
 */
void browser_site_list_free(browser_site_list *list);

/* ── Settings ───────────────────────────────────────────────────────────── */

/*
 * browser_store_setting — one setting, or its default.
 *
 * Inputs:
 *   s   — the store.
 *   key — a BROWSER_SETTING_* key.
 *   def — what to answer when the key is unset (or on error); may be NULL.
 *
 * Output:
 *   malloc'd value, or NULL when unset and def is NULL.
 */
char *browser_store_setting(browser_store *s, const char *key, const char *def);

/*
 * browser_store_set_setting — write (or remove) one setting.
 *
 * Inputs:
 *   s     — the store.
 *   key   — a BROWSER_SETTING_* key.
 *   value — the value, or NULL to remove the key.
 *   err   — optional error out-param.
 */
int browser_store_set_setting(browser_store *s, const char *key, const char *value, char **err);

#endif /* BROWSER_STORE_H */
