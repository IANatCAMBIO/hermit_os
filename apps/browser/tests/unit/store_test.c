/*
 * store_test — the data layer over the shared database: bookmarks,
 * history, sites, settings, the change poll.
 */

#include "check.h"
#include "store.h"

int
main(void)
{
    char scratch[1024];
    check_scratch_dir(scratch, sizeof scratch);

    char *err = NULL;
    browser_store *s = browser_store_open(0, &err);
    check(s == NULL && err != NULL, "open: a missing database is refused without create");
    free(err);
    err = NULL;
    s = browser_store_open(1, &err);
    check(s != NULL, "open: created");
    if (s == NULL) {
        printf("     %s\n", err != NULL ? err : "?");
        return check_result();
    }
    check(!browser_store_changed(s), "changed: not at first");

    /* Bookmarks: a tree.  A folder is a row with no URL; rows name their
     * parent; the list comes parents first, each folder's rows in order.
     * Opening made the Bookmarks Toolbar folder, the first top-level row. */
    int64_t toolbar = 0;
    check(browser_store_folder_find(s, BROWSER_BOOKMARKS_TOOLBAR, 0, &toolbar, &err) == 1 && toolbar > 0,
          "open: the Bookmarks Toolbar folder is there from the start");
    int64_t work = browser_store_folder_add(s, "Work", 0, 999, &err);
    int64_t a = browser_store_bookmark_add(s, "A", "https://a.example/", 0, 1000, &err);
    int64_t b = browser_store_bookmark_add(s, "B", "https://b.example/", work, 1001, &err);
    int64_t c = browser_store_bookmark_add(s, "C", "https://c.example/x", work, 1002, &err);
    check(work > 0 && a > work && b > a && c > b, "bookmark: a folder and three bookmarks added");
    check(browser_store_bookmark_add(s, "bad", "   ", 0, 0, &err) < 0, "bookmark: an empty URL is refused");
    free(err);
    err = NULL;
    check(browser_store_bookmark_add(s, "bad", "https://x.example/", a, 0, &err) < 0, "bookmark: a bookmark is not a parent");
    free(err);
    err = NULL;
    check(browser_store_folder_add(s, "  ", 0, 0, &err) < 0, "folder: a blank name is refused");
    free(err);
    err = NULL;
    browser_bookmark_list list = { 0 };
    check(browser_store_bookmarks(s, NULL, &list, &err) == 0 && list.count == 5, "bookmark: list of five, the toolbar folder among them");
    check(list.count == 5 && list.items[0].id == toolbar
          && list.items[1].id == work && browser_bookmark_is_folder(&list.items[1]) && list.items[1].parent_id == 0
          && list.items[2].id == b && list.items[2].parent_id == work && list.items[3].id == c && list.items[4].id == a,
          "bookmark: outline order: the toolbar folder, Work, then its rows, then A after it at the top level");
    browser_bookmark_list_free(&list);
    check(browser_store_bookmarks(s, "c.ex", &list, &err) == 0 && list.count == 1 && list.items[0].id == c, "bookmark: search by URL");
    browser_bookmark_list_free(&list);
    check(browser_store_bookmarks(s, "b", &list, &err) == 0 && list.count >= 1, "bookmark: search by title");
    browser_bookmark_list_free(&list);
    int64_t found = 0;
    check(browser_store_bookmark_find(s, "https://b.example/", &found, &err) == 1 && found == b, "bookmark: find by URL");
    check(browser_store_bookmark_find(s, "https://none.example/", &found, &err) == 0, "bookmark: find misses");
    check(browser_store_bookmark_find(s, "", &found, &err) == 0, "bookmark: a folder is never found as a bookmark");
    check(browser_store_bookmark_update(s, b, "B2", "https://b.example/", &err) == 0, "bookmark: update");
    check(browser_store_bookmark_update(s, work, "Work!", "https://ignored.example/", &err) == 0, "folder: renamed, its URL stays empty");
    check(browser_store_folder_find(s, "Work!", 0, &found, &err) == 1 && found == work, "folder: found by name inside its parent");
    check(browser_store_folder_find(s, "Work!", work, &found, &err) == 0, "folder: not found where it is not");
    /* Paths: "Work! / Clients" is Clients inside Work!; resolving makes the
     * levels that are missing, and finding without making does not. */
    int64_t clients = 0;
    check(browser_store_folder_by_path(s, "Work! / Clients", 0, &clients, &err) == 0, "path: a missing level is not found");
    check(browser_store_folder_by_path(s, "Work! / Clients", 1, &clients, &err) == 1 && clients > 0, "path: made when asked");
    check(browser_store_folder_find(s, "Clients", work, &found, &err) == 1 && found == clients, "path: Clients sits inside Work!");
    check(browser_store_folder_by_path(s, " Work! /  / Clients / ", 0, &found, &err) == 1 && found == clients,
          "path: levels are trimmed and blank ones skipped");
    check(browser_store_folder_by_path(s, "", 1, &found, &err) == 1 && found == 0, "path: the empty path is the top level");
    int64_t d = browser_store_bookmark_add(s, "D", "https://d.example/", clients, 1003, &err);
    check(browser_store_bookmarks(s, NULL, &list, &err) == 0 && list.count == 7
          && list.items[4].id == clients && list.items[5].id == d && list.items[6].id == a,
          "bookmark: a folder's contents follow it, nested folders' theirs");
    char *folder_path = browser_bookmark_list_path(&list, clients);
    check(folder_path != NULL && strcmp(folder_path, "Work! / Clients") == 0, "path: a folder's path from the list");
    free(folder_path);
    folder_path = browser_bookmark_list_path(&list, 0);
    check(folder_path != NULL && folder_path[0] == '\0', "path: the top level's is empty");
    free(folder_path);
    check(browser_bookmark_list_find(&list, d) != NULL && browser_bookmark_list_find(&list, 424242) == NULL, "list: find by id");
    browser_bookmark_list_free(&list);
    /* Moves: to the end of another folder; a folder never into itself or
     * below itself; a bookmark is no destination. */
    check(browser_store_bookmark_move(s, a, clients, 0, &err) == 0, "move: a bookmark into a folder");
    check(browser_store_bookmarks(s, NULL, &list, &err) == 0 && list.items[list.count - 1].id == a
          && list.items[list.count - 1].parent_id == clients, "move: it is last there");
    browser_bookmark_list_free(&list);
    check(browser_store_bookmark_move(s, work, clients, 0, &err) != 0, "move: a folder not into a folder inside it");
    free(err);
    err = NULL;
    check(browser_store_bookmark_move(s, work, work, 0, &err) != 0, "move: a folder not into itself");
    free(err);
    err = NULL;
    check(browser_store_bookmark_move(s, a, b, 0, &err) != 0, "move: not into a bookmark");
    free(err);
    err = NULL;
    check(browser_store_bookmark_move(s, clients, 0, 0, &err) == 0, "move: a folder to the top level");
    check(browser_store_bookmarks(s, NULL, &list, &err) == 0 && browser_bookmark_list_find(&list, clients)->parent_id == 0
          && browser_bookmark_list_find(&list, d)->parent_id == clients, "move: its contents came along");
    browser_bookmark_list_free(&list);
    check(browser_store_bookmark_move(s, a, 0, 0, &err) == 0, "move: back to the top level");
    /* Placing: before a row of the folder, which renumbers the folder;
     * before a row elsewhere is refused. */
    check(browser_store_bookmark_move(s, a, clients, d, &err) == 0, "place: a bookmark before another in a folder");
    check(browser_store_bookmarks(s, NULL, &list, &err) == 0, "place: list");
    {
        const browser_bookmark *pa = browser_bookmark_list_find(&list, a), *pd = browser_bookmark_list_find(&list, d);
        check(pa->parent_id == clients && pd->parent_id == clients && pa->position + 1 == pd->position,
              "place: it sits right before that row");
        size_t ia = 0, id_ = 0;
        for (size_t i = 0; i < list.count; i++) {
            if (list.items[i].id == a) { ia = i; }
            if (list.items[i].id == d) { id_ = i; }
        }
        check(ia + 1 == id_, "place: the tree lists it first");
    }
    browser_bookmark_list_free(&list);
    check(browser_store_bookmark_move(s, d, clients, a, &err) == 0, "place: and the other way round");
    check(browser_store_bookmarks(s, NULL, &list, &err) == 0 && browser_bookmark_list_find(&list, d)->position == 0
          && browser_bookmark_list_find(&list, a)->position == 1, "place: positions renumbered 0, 1");
    browser_bookmark_list_free(&list);
    check(browser_store_bookmark_move(s, a, 0, d, &err) != 0, "place: not before a row of another folder");
    /* At the top level too: the newer row placed before the older one
     * lands before it (the top level's shift takes a NULL parent). */
    check(browser_store_bookmark_move(s, d, 0, 0, &err) == 0 && browser_store_bookmark_move(s, a, 0, 0, &err) == 0,
          "place: two rows back at the top level");
    check(browser_store_bookmark_move(s, d, 0, clients, &err) == 0, "place: the newer top-level row before an older one");
    check(browser_store_bookmarks(s, NULL, &list, &err) == 0
          && browser_bookmark_list_find(&list, d)->position + 1 == browser_bookmark_list_find(&list, clients)->position,
          "place: it sits right before that row at the top level");
    browser_bookmark_list_free(&list);
    check(browser_store_bookmark_move(s, d, clients, 0, &err) == 0, "place: back into the folder");
    free(err);
    err = NULL;
    check(browser_store_bookmark_move(s, a, 0, 0, &err) == 0, "place: back to the top level, last");
    /* Removing a folder removes everything in it. */
    check(browser_store_bookmark_remove(s, clients, &err) == 0, "folder: remove");
    check(browser_store_bookmarks(s, NULL, &list, &err) == 0 && list.count == 5
          && browser_bookmark_list_find(&list, d) == NULL, "folder: its bookmark went with it");
    browser_bookmark_list_free(&list);
    check(browser_store_bookmark_remove(s, a, &err) == 0, "bookmark: remove");
    check(browser_store_bookmark_find(s, "https://a.example/", &found, &err) == 0, "bookmark: gone");

    /* History. */
    check(browser_store_history_record(s, "https://news.example/today", "News", 2000, &err) == 0, "history: record");
    check(browser_store_history_record(s, "https://news.example/today", "News again", 2001, &err) == 0, "history: record again");
    check(browser_store_history_record(s, "https://www.other.example/", "", 1500, &err) == 0, "history: another");
    browser_visit_list visits = { 0 };
    check(browser_store_history(s, NULL, 10, &visits, &err) == 0 && visits.count == 2, "history: two rows");
    check(visits.count == 2 && visits.items[0].visits == 2 && visits.items[0].last_visit == 2001
          && visits.items[0].first_visit == 2000 && strcmp(visits.items[0].title, "News again") == 0, "history: upsert counts visits, keeps the first visit");
    int64_t other_id = visits.count == 2 ? visits.items[1].id : 0;
    browser_visit_list_free(&visits);
    check(browser_store_history_title(s, "https://www.other.example/", "Other", &err) == 0, "history: title set later");
    check(browser_store_history(s, "other", 10, &visits, &err) == 0 && visits.count == 1 && strcmp(visits.items[0].title, "Other") == 0, "history: search");
    browser_visit_list_free(&visits);
    char *completion = NULL;
    check(browser_store_history_complete(s, "news", &completion, &err) == 1 && strcmp(completion, "https://news.example/today") == 0, "complete: after the scheme");
    free(completion);
    completion = NULL;
    check(browser_store_history_complete(s, "other", &completion, &err) == 1 && strcmp(completion, "https://www.other.example/") == 0, "complete: after www.");
    free(completion);
    completion = NULL;
    check(browser_store_history_complete(s, "https://ne", &completion, &err) == 1, "complete: from the start");
    free(completion);
    completion = NULL;
    check(browser_store_history_complete(s, "zzz", &completion, &err) == 0, "complete: nothing");
    /* Visits recorded from here on, with the list already read. */
    for (int i = 0; i < 3; i++) {
        browser_store_history_record(s, "https://www.news.example/tomorrow", "", 3000 + i, &err);
    }
    check(browser_store_history_complete(s, "news", &completion, &err) == 1 && strcmp(completion, "https://www.news.example/tomorrow") == 0, "complete: a new page, once visited most");
    free(completion);
    completion = NULL;
    browser_store_history_record(s, "https://news.example/today", "", 3010, &err);
    check(browser_store_history_complete(s, "news", &completion, &err) == 1 && strcmp(completion, "https://news.example/today") == 0, "complete: as often visited, the latest first");
    free(completion);
    completion = NULL;
    check(browser_store_history_remove(s, other_id, &err) == 0, "history: remove one");
    check(browser_store_history_clear(s, 0, &err) == 0, "history: clear");
    check(browser_store_history(s, NULL, 10, &visits, &err) == 0 && visits.count == 0, "history: empty");
    browser_visit_list_free(&visits);

    /* Sites. */
    int block = 0, zoom = 0;
    check(browser_store_site_block_ads(s, "x.example", &block, &err) == 0 && block == 1, "site: blocked by default");
    check(browser_store_site_set_block_ads(s, "x.example", 0, &err) == 0, "site: allow");
    check(browser_store_site_block_ads(s, "x.example", &block, &err) == 0 && block == 0, "site: allowed");
    check(browser_store_site_set_zoom(s, "x.example", 120, &err) == 0, "site: zoom");
    check(browser_store_site_zoom(s, "x.example", &zoom, &err) == 0 && zoom == 120, "site: zoom read");
    check(browser_store_site_set_block_ads(s, "x.example", 1, &err) == 0 && browser_store_site_set_zoom(s, "x.example", 100, &err) == 0, "site: back to defaults");
    check(browser_store_site_zoom(s, "x.example", &zoom, &err) == 0 && zoom == 100, "site: default zoom");

    /* Settings. */
    char *value = browser_store_setting(s, BROWSER_SETTING_HOME, "dflt");
    check_str(value, "dflt", "setting: default");
    free(value);
    check(browser_store_set_setting(s, BROWSER_SETTING_HOME, "https://h.example/", &err) == 0, "setting: set");
    value = browser_store_setting(s, BROWSER_SETTING_HOME, "dflt");
    check_str(value, "https://h.example/", "setting: read back");
    free(value);
    check(browser_store_set_setting(s, BROWSER_SETTING_HOME, NULL, &err) == 0, "setting: unset");
    value = browser_store_setting(s, BROWSER_SETTING_HOME, NULL);
    check(value == NULL, "setting: unset reads NULL");

    /* The change poll sees another connection's writes, not our own. */
    check(!browser_store_changed(s), "changed: our own writes are not reported");
    char *path = shared_db_path(NULL);
    shared_db *other = shared_db_open_existing(path, &err);
    free(path);
    check(other != NULL, "changed: a second connection opens");
    if (other != NULL) {
        shared_db_begin(other, NULL);
        sqlite3_exec(shared_db_handle(other), "INSERT INTO browser_bookmark (title, url) VALUES ('z', 'https://z.example/')", NULL, NULL, NULL);
        shared_db_commit(other, NULL);
        check(browser_store_changed(s), "changed: the other connection's write is reported");
        check(!browser_store_changed(s), "changed: once");
        shared_db_begin(other, NULL);
        sqlite3_exec(shared_db_handle(other), "UPDATE settings SET value = 'x' WHERE key = 'nothing'", NULL, NULL, NULL);
        shared_db_commit(other, NULL);
        shared_db_close(other);
    }
    /* Autofill: addresses and cards. */
    browser_address addr = { .given_name = "Ian", .family_name = "Example", .street = "1 Road\nFlat 2",
                             .city = "Town", .postal_code = "AB1 2CD", .country = "GB", .email = "ian@example.com",
                             .created_at = 5000 };
    int64_t a1 = browser_store_address_add(s, &addr, &err);
    check(a1 > 0, "address: added");
    browser_address blank = { 0 };
    check(browser_store_address_add(s, &blank, &err) < 0, "address: an empty one is refused");
    free(err);
    err = NULL;
    browser_address_list addresses = { 0 };
    check(browser_store_addresses(s, &addresses, &err) == 0 && addresses.count == 1
          && strcmp(addresses.items[0].street, "1 Road\nFlat 2") == 0 && strcmp(addresses.items[0].organization, "") == 0
          && addresses.items[0].created_at == 5000, "address: listed with every column, NULLs as ''");
    browser_address_list_free(&addresses);
    addr.id   = a1;
    addr.city = "City";
    check(browser_store_address_update(s, &addr, &err) == 0, "address: updated");
    browser_store_addresses(s, &addresses, NULL);
    check(addresses.count == 1 && strcmp(addresses.items[0].city, "City") == 0, "address: the update took");
    browser_address_list_free(&addresses);
    check(browser_store_address_remove(s, a1, &err) == 0, "address: removed");
    browser_store_addresses(s, &addresses, NULL);
    check(addresses.count == 0, "address: gone");
    browser_address_list_free(&addresses);

    browser_card card = { .holder = "Ian Example", .last4 = "4242", .exp_month = 12, .exp_year = 2030, .created_at = 6000 };
    int64_t c1 = browser_store_card_add(s, &card, &err);
    check(c1 > 0, "card: added");
    browser_card bad = card;
    bad.last4 = "42";
    check(browser_store_card_add(s, &bad, &err) < 0, "card: last4 must be four digits");
    free(err);
    err = NULL;
    bad = card;
    bad.exp_month = 13;
    check(browser_store_card_add(s, &bad, &err) < 0, "card: the month must be 1-12");
    free(err);
    err = NULL;
    browser_card_list cards = { 0 };
    check(browser_store_cards(s, &cards, &err) == 0 && cards.count == 1 && strcmp(cards.items[0].last4, "4242") == 0
          && cards.items[0].exp_year == 2030, "card: listed");
    browser_card_list_free(&cards);
    card.id       = c1;
    card.exp_year = 2031;
    check(browser_store_card_update(s, &card, &err) == 0, "card: updated");
    browser_store_cards(s, &cards, NULL);
    check(cards.count == 1 && cards.items[0].exp_year == 2031, "card: the update took");
    browser_card_list_free(&cards);
    check(browser_store_card_remove(s, c1, &err) == 0, "card: removed");
    browser_store_cards(s, &cards, NULL);
    check(cards.count == 0, "card: gone");
    browser_card_list_free(&cards);

    browser_store_close(s);
    free(err);
    return check_result();
}
