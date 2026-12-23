/*
 * orphan_test — checks for the leftover-file scanner and the string helpers
 * it leans on.
 *
 * The scan is driven over a seeded home directory: HOME is pointed at a
 * scratch tree, so every ~-relative location the scanner knows about is one
 * this test laid out itself.  The absolute locations (/Library and the
 * package receipts) are still the real ones, so the assertions only ever ask
 * about paths inside the scratch tree and never about the total.
 *
 * Nothing here deletes anything: the scanner only reports.
 */

#include "test_check.h"
#include "orphan.h"
#include "scan.h"
#include "util.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

/*
 * make_dirs — create a directory and every parent it needs.
 *
 * Inputs:
 *   path — directory to create
 * Output:
 *   none; failures surface later as a missing finding.
 */
static void
make_dirs(const char *path)
{
    char buf[APP_MAX_PATH];
    size_t len = strlen(path);

    snprintf(buf, sizeof(buf), "%s", path);
    for (size_t i = 1; i < len; i++) {
        if (buf[i] == '/') {
            buf[i] = '\0';
            mkdir(buf, 0755);
            buf[i] = '/';
        }
    }
    mkdir(buf, 0755);
}

/*
 * make_file — create a file with some bytes in it, creating its directory.
 *
 * Inputs:
 *   path — file to write
 *   size — how many bytes to put in it
 * Output:
 *   none.
 */
static void
make_file(const char *path, int size)
{
    char dir[APP_MAX_PATH];
    char *slash;
    FILE *fp;

    snprintf(dir, sizeof(dir), "%s", path);
    slash = strrchr(dir, '/');
    if (slash != NULL) {
        *slash = '\0';
        make_dirs(dir);
    }
    fp = fopen(path, "w");
    if (fp == NULL)
        return;
    for (int i = 0; i < size; i++)
        fputc('x', fp);
    fclose(fp);
}

/*
 * find_item — look for a path among everything the scan reported.
 *
 * Inputs:
 *   list  — a completed scan
 *   path  — the path to look for
 *   group — set to the group it was found in, or left alone; may be NULL
 * Output:
 *   the item, or NULL if the scan did not report that path.
 */
static const orphan_item_t *
find_item(const orphan_list_t *list, const char *path, const orphan_group_t **group)
{
    for (int i = 0; i < list->count; i++) {
        for (int j = 0; j < list->groups[i].count; j++) {
            if (strcmp(list->groups[i].items[j].path, path) == 0) {
                if (group != NULL)
                    *group = &list->groups[i];
                return &list->groups[i].items[j];
            }
        }
    }
    return NULL;
}

/* Counts how many times the progress callback ran, and stops it after two. */
static int g_progress_calls;

/*
 * stop_early — a progress callback that cancels almost at once, used to check
 * that a cancelled scan comes back rather than running to the end.
 *
 * Inputs:  where — unused, ctx — unused
 * Output:  1 for the first two calls, then 0.
 */
static int
stop_early(const char *where, void *ctx)
{
    (void)where;
    (void)ctx;
    return ++g_progress_calls <= 2;
}

/*
 * test_helpers — the string helpers the scanner is built on.
 */
static void
test_helpers(void)
{
    char out[SCAN_TOKEN_MAX];
    app_fingerprint_t fp;
    app_info_t app;

    printf("helpers\n");

    check(shell_quote("plain", out, sizeof(out)) && strcmp(out, "'plain'") == 0,
          "shell_quote wraps a plain word");
    check(shell_quote("it's", out, sizeof(out)) && strcmp(out, "'it'\\''s'") == 0,
          "shell_quote splices an embedded quote");
    check(shell_quote("$(rm -rf /)", out, sizeof(out)) && strcmp(out, "'$(rm -rf /)'") == 0,
          "shell_quote leaves a substitution inert");
    check(shell_quote("toolong", out, 4) == 0, "shell_quote refuses a buffer that is too small");

    scan_name_base("com.foo.bar.plist", out, sizeof(out));
    check(strcmp(out, "com.foo.bar") == 0, "scan_name_base drops a known extension");
    scan_name_base("Some Folder", out, sizeof(out));
    check(strcmp(out, "Some Folder") == 0, "scan_name_base leaves a plain name alone");
    scan_name_token("Bartender 6.plist", out, sizeof(out));
    check(strcmp(out, "bartender6") == 0, "scan_name_token lowercases and strips punctuation");

    memset(&app, 0, sizeof(app));
    snprintf(app.name, sizeof(app.name), "%s", "Rectangle");
    snprintf(app.bundle_id, sizeof(app.bundle_id), "%s", "com.knollsoft.Rectangle");
    scan_fingerprint(&app, &fp, SCAN_SENSITIVITY_ENHANCED);
    check(strcmp(fp.normalized_name, "rectangle") == 0, "fingerprint normalizes the name");
    check(strcmp(fp.bundle_tail, "knollsoftrectangle") == 0, "fingerprint joins the bundle tail");
    check(strcmp(fp.company, "knollsoft") == 0, "fingerprint keeps the company component");
    check(scan_name_matches("com.knollsoft.Rectangle.plist", &fp, SCAN_SENSITIVITY_ENHANCED),
          "a preference file matches its app");
    check(!scan_name_matches("com.other.Thing.plist", &fp, SCAN_SENSITIVITY_ENHANCED),
          "an unrelated preference file does not match");
    check(!scan_name_matches("-", &fp, SCAN_SENSITIVITY_STRICT),
          "a name with no letters never matches");
}

/*
 * seed — lay out the scratch home directory the scan is run over.
 *
 * Inputs:
 *   home — the scratch home, already created
 * Output:
 *   none.
 */
static void
seed(const char *home)
{
    char path[APP_MAX_PATH];

    /* An app that is gone: a support folder, its preferences, its container. */
    snprintf(path, sizeof(path), "%s/Library/Application Support/GhostApp/state.db", home);
    make_file(path, 512);
    snprintf(path, sizeof(path), "%s/Library/Preferences/com.ghostly.GhostApp.plist", home);
    make_file(path, 64);
    snprintf(path, sizeof(path), "%s/Library/Group Containers/ABCDE12345.com.ghostly.GhostApp", home);
    make_dirs(path);

    /* An app that is still installed, and so must be left alone. */
    snprintf(path, sizeof(path), "%s/Library/Application Support/LiveApp/state.db", home);
    make_file(path, 512);
    snprintf(path, sizeof(path), "%s/Library/Preferences/com.example.LiveApp.plist", home);
    make_file(path, 64);

    /* An app whose folder is named more briefly than the app itself. */
    snprintf(path, sizeof(path), "%s/Library/Application Support/Sidecar/state.db", home);
    make_file(path, 64);

    /*
     * A departed app whose name happens to appear in the middle of an
     * installed package's name.  That is a coincidence, not ownership.
     */
    snprintf(path, sizeof(path), "%s/Library/Application Support/Microsoft/state.db", home);
    make_file(path, 64);

    /* Things that must never be offered: macOS's own, a UUID, a dot-file. */
    snprintf(path, sizeof(path), "%s/Library/Application Support/com.apple.SomeService", home);
    make_dirs(path);
    snprintf(path, sizeof(path), "%s/Library/Application Scripts/DE6A53D1-788F-472C-8A5C-947E9664C4F3", home);
    make_dirs(path);
    snprintf(path, sizeof(path), "%s/Library/Caches/GeoServices", home);
    make_dirs(path);
    snprintf(path, sizeof(path), "%s/.ssh/id_ed25519", home);
    make_file(path, 32);

    /* A dot-directory from an app that is gone: found, but never a strong call. */
    snprintf(path, sizeof(path), "%s/.ghostdots/config", home);
    make_file(path, 32);

    /* An application bundle is an installed app, not a leftover file. */
    snprintf(path, sizeof(path), "%s/.local/share/Stray.app/Contents", home);
    make_dirs(path);

    /*
     * Library itself: plenty of apps keep their data in ~/Library/<Name>
     * rather than under Application Support.
     */
    snprintf(path, sizeof(path), "%s/Library/foobar2000-v2/config", home);
    make_file(path, 128);
    /* A vendor folder whose app is installed, named in the middle of its
     * bundle identifier the way com.objective-see.lulu.app is. */
    snprintf(path, sizeof(path), "%s/Library/VendorworksCo/data", home);
    make_file(path, 64);
    /* A short name that happens to sit inside an installed app's identifier
     * must not be claimed by it. */
    snprintf(path, sizeof(path), "%s/Library/Code/data", home);
    make_file(path, 64);
    /* macOS's own Library folders are never offered. */
    snprintf(path, sizeof(path), "%s/Library/Keychains", home);
    make_dirs(path);
    snprintf(path, sizeof(path), "%s/Library/Mobile Documents", home);
    make_dirs(path);
}

/*
 * test_scan — run the scanner over the seeded home and check what it made of
 * each case.
 *
 * Inputs:
 *   home — the seeded scratch home
 */
static void
test_scan(const char *home)
{
    app_info_t installed[5];
    orphan_list_t *list;
    const orphan_group_t *group = NULL;
    const orphan_item_t *item;
    char path[APP_MAX_PATH];

    printf("scan\n");

    memset(installed, 0, sizeof(installed));
    snprintf(installed[0].name, sizeof(installed[0].name), "%s", "LiveApp");
    snprintf(installed[0].bundle_id, sizeof(installed[0].bundle_id), "%s", "com.example.LiveApp");
    /* Named more fully than its support folder, as "Netskope Client" is. */
    snprintf(installed[1].name, sizeof(installed[1].name), "%s", "Sidecar Studio");
    snprintf(installed[1].bundle_id, sizeof(installed[1].bundle_id), "%s", "com.vendor.sidecar.Sidecar-Studio");
    /*
     * Named like the MacPorts port py313-microsoft-security-utilities-secret-masker,
     * which must not thereby own every Microsoft file on the disk.
     */
    snprintf(installed[2].name, sizeof(installed[2].name), "%s",
             "py313-microsoft-security-utilities-secret-masker");
    /* Its vendor is the middle of its bundle identifier, as LuLu's is. */
    snprintf(installed[3].name, sizeof(installed[3].name), "%s", "Widgetry");
    snprintf(installed[3].bundle_id, sizeof(installed[3].bundle_id), "%s",
             "com.vendorworks-co.widgetry.app");
    /* "code" sits inside this identifier, and must not thereby own it. */
    snprintf(installed[4].name, sizeof(installed[4].name), "%s", "Xcode");
    snprintf(installed[4].bundle_id, sizeof(installed[4].bundle_id), "%s", "com.apple.dt.Xcode");

    list = orphan_scan(installed, 5, SCAN_SENSITIVITY_DEEP, NULL, NULL);
    check(list != NULL, "the scan returns a list");
    if (list == NULL)
        return;
    check(!list->cancelled, "an uninterrupted scan is not marked cancelled");

    snprintf(path, sizeof(path), "%s/Library/Application Support/GhostApp", home);
    item = find_item(list, path, &group);
    check(item != NULL, "a departed app's support folder is reported");
    check(item != NULL && item->size >= 512, "its size is measured");

    snprintf(path, sizeof(path), "%s/Library/Preferences/com.ghostly.GhostApp.plist", home);
    item = find_item(list, path, NULL);
    check(item != NULL, "its preference file is reported");
    check(item != NULL && item->confidence == ORPHAN_CONFIDENCE_STRONG,
          "a preference file is a strong call");

    snprintf(path, sizeof(path), "%s/Library/Group Containers/ABCDE12345.com.ghostly.GhostApp", home);
    item = find_item(list, path, NULL);
    check(item != NULL, "its group container is reported despite the team-ID prefix");
    check(group != NULL && group->count >= 3,
          "all three are filed under one app");

    snprintf(path, sizeof(path), "%s/Library/Application Support/LiveApp", home);
    check(find_item(list, path, NULL) == NULL, "an installed app's folder is left alone");
    snprintf(path, sizeof(path), "%s/Library/Preferences/com.example.LiveApp.plist", home);
    check(find_item(list, path, NULL) == NULL, "an installed app's preferences are left alone");

    snprintf(path, sizeof(path), "%s/Library/Application Support/Sidecar", home);
    check(find_item(list, path, NULL) == NULL,
          "a folder named more briefly than its app is left alone");

    snprintf(path, sizeof(path), "%s/Library/Application Support/Microsoft", home);
    check(find_item(list, path, NULL) != NULL,
          "a name buried inside an installed package's name does not claim it");

    snprintf(path, sizeof(path), "%s/Library/Application Support/com.apple.SomeService", home);
    check(find_item(list, path, NULL) == NULL, "macOS's own files are never offered");
    snprintf(path, sizeof(path), "%s/Library/Application Scripts/DE6A53D1-788F-472C-8A5C-947E9664C4F3", home);
    check(find_item(list, path, NULL) == NULL, "a UUID names no app, so it is not offered");
    snprintf(path, sizeof(path), "%s/Library/Caches/GeoServices", home);
    check(find_item(list, path, NULL) == NULL, "a known macOS cache is not offered");
    snprintf(path, sizeof(path), "%s/.ssh", home);
    check(find_item(list, path, NULL) == NULL, "a dot-file that holds credentials is not offered");
    snprintf(path, sizeof(path), "%s/.local/share/Stray.app", home);
    check(find_item(list, path, NULL) == NULL, "an application bundle is not a leftover file");

    snprintf(path, sizeof(path), "%s/Library/foobar2000-v2", home);
    check(find_item(list, path, NULL) != NULL,
          "an app's folder directly in Library is reported");
    snprintf(path, sizeof(path), "%s/Library/VendorworksCo", home);
    check(find_item(list, path, NULL) == NULL,
          "a vendor folder named inside its app's bundle identifier is left alone");
    snprintf(path, sizeof(path), "%s/Library/Code", home);
    check(find_item(list, path, NULL) != NULL,
          "a short name buried in an installed app's identifier does not claim it");
    snprintf(path, sizeof(path), "%s/Library/Keychains", home);
    check(find_item(list, path, NULL) == NULL, "macOS's own Library folders are not offered");
    snprintf(path, sizeof(path), "%s/Library/Mobile Documents", home);
    check(find_item(list, path, NULL) == NULL, "iCloud Drive is not offered");
    snprintf(path, sizeof(path), "%s/Library/Application Support", home);
    check(find_item(list, path, NULL) == NULL,
          "a folder the scan walks into is never itself a candidate");

    snprintf(path, sizeof(path), "%s/.ghostdots", home);
    item = find_item(list, path, NULL);
    check(item != NULL, "a departed app's dot-directory is reported");
    check(item == NULL || item->confidence == ORPHAN_CONFIDENCE_WEAK,
          "a dot-directory is never more than a weak call");

    for (int i = 1; i < list->count; i++) {
        check(list->groups[i - 1].total_size >= list->groups[i].total_size,
              "groups come back largest first");
        if (list->groups[i - 1].total_size < list->groups[i].total_size)
            break;
    }

    orphan_free(list);
}

/*
 * find_leftover — look for a path among an app's leftovers.
 *
 * Inputs:
 *   list — a completed scan
 *   home — the scratch home
 *   rest — the path below it
 * Output:
 *   the leftover, or NULL if the scan did not offer that path.
 */
static const leftover_t *
find_leftover(const leftover_list_t *list, const char *home, const char *rest)
{
    char path[APP_MAX_PATH];

    snprintf(path, sizeof(path), "%s/%s", home, rest);
    for (int i = 0; i < list->count; i++) {
        if (strcmp(list->items[i].path, path) == 0)
            return &list->items[i];
    }
    return NULL;
}

/*
 * test_leftovers — what deleting one app offers, at the widest sensitivity,
 * with other apps of the same company and of the same name around.
 *
 * Inputs:
 *   home — the scratch home
 */
static void
test_leftovers(const char *home)
{
    static const char *const files[] = {
        "Library/Application Support/Jotter/notes.db",
        "Library/Preferences/com.acmeworks.jotter.plist",
        "Library/Application Support/Acme/com.acmeworks.jotter.helper/state",
        "Library/Application Support/Acmeworks/shared.db",
        "Library/Preferences/com.acmeworks.painter.plist",
        "Library/Preferences/com.acmeworks.jotter.beta.plist",
        "Library/Application Support/Other App/Jotter/data",
        "Library/Application Support/Hermit OS/shared_data.db",
        "Library/Containers/com.apple.jotter/data",
        "Documents/Jotter/letter.txt",
    };
    app_info_t installed[3];
    leftover_list_t *list;
    const leftover_t *item;
    char path[APP_MAX_PATH], link[APP_MAX_PATH];

    printf("leftovers\n");
    for (size_t i = 0; i < sizeof(files) / sizeof(files[0]); i++) {
        snprintf(path, sizeof(path), "%s/%s", home, files[i]);
        make_file(path, 64);
    }
    snprintf(path, sizeof(path), "%s/Documents", home);
    snprintf(link, sizeof(link), "%s/Library/Application Support/Linked", home);
    check(symlink(path, link) == 0, "a link to the documents is made");

    memset(installed, 0, sizeof(installed));
    snprintf(installed[0].name, sizeof(installed[0].name), "%s", "Jotter");
    snprintf(installed[0].bundle_id, sizeof(installed[0].bundle_id), "%s", "com.acmeworks.jotter");
    snprintf(installed[1].name, sizeof(installed[1].name), "%s", "Painter");
    snprintf(installed[1].bundle_id, sizeof(installed[1].bundle_id), "%s", "com.acmeworks.painter");
    snprintf(installed[2].name, sizeof(installed[2].name), "%s", "Jotter Beta");
    snprintf(installed[2].bundle_id, sizeof(installed[2].bundle_id), "%s", "com.acmeworks.jotter.beta");

    list = scan_leftovers(&installed[0], installed, 3, SCAN_SENSITIVITY_DEEP);
    check(list != NULL, "the scan returns a list");
    if (list == NULL)
        return;
    item = find_leftover(list, home, "Library/Application Support/Jotter");
    check(item != NULL && item->sure, "the app's own folder is offered as certain");
    item = find_leftover(list, home, "Library/Preferences/com.acmeworks.jotter.plist");
    check(item != NULL && item->sure, "so are its preferences");
    item = find_leftover(list, home, "Library/Application Support/Acme/com.acmeworks.jotter.helper");
    check(item != NULL && item->sure, "and a folder with its bundle ID one level down");
    item = find_leftover(list, home, "Library/Application Support/Acmeworks");
    check(item != NULL && !item->sure, "the company's folder is offered as a guess only");
    check(find_leftover(list, home, "Library/Preferences/com.acmeworks.painter.plist") == NULL,
          "another app of the company keeps its preferences");
    check(find_leftover(list, home, "Library/Preferences/com.acmeworks.jotter.beta.plist") == NULL,
          "so does one whose bundle ID starts with this app's");
    check(find_leftover(list, home, "Library/Application Support/Other App/Jotter") == NULL,
          "a folder of the app's name inside another app's is left alone");
    check(find_leftover(list, home, "Library/Application Support/Hermit OS") == NULL &&
          find_leftover(list, home, "Library/Containers/com.apple.jotter") == NULL,
          "the shared Hermit OS folder and macOS's own files are never offered");
    check(find_leftover(list, home, "Library/Application Support/Linked/Jotter") == NULL,
          "a link is not followed");
    scan_free(list);

    snprintf(installed[1].name, sizeof(installed[1].name), "%s", "Jotter");
    snprintf(installed[1].bundle_id, sizeof(installed[1].bundle_id), "%s", "org.elsewhere.other");
    list = scan_leftovers(&installed[0], installed, 2, SCAN_SENSITIVITY_STRICT);
    item = list != NULL ? find_leftover(list, home, "Library/Application Support/Jotter") : NULL;
    check(item != NULL && !item->sure, "a folder two installed apps are named for is a guess");
    scan_free(list);

    snprintf(installed[0].name, sizeof(installed[0].name), "%s", "Solitaire");
    snprintf(installed[0].bundle_id, sizeof(installed[0].bundle_id), "%s", "io.camb.hermit.solitaire");
    list = scan_leftovers(&installed[0], NULL, 0, SCAN_SENSITIVITY_DEEP);
    check(list != NULL && find_leftover(list, home, "Library/Application Support/Hermit OS") == NULL,
          "deleting a Hermit OS app never offers the folder they all share");
    scan_free(list);
}

/*
 * test_cancel — a scan that is asked to stop comes back early and says so.
 */
static void
test_cancel(void)
{
    orphan_list_t *list;

    printf("cancel\n");
    g_progress_calls = 0;
    list = orphan_scan(NULL, 0, SCAN_SENSITIVITY_DEEP, stop_early, NULL);
    check(list != NULL, "a cancelled scan still returns a list");
    check(list == NULL || list->cancelled, "the list says it was cancelled");
    check(g_progress_calls <= 3, "the scan stopped at the first refusal");
    orphan_free(list);
}

/*
 * main — seed a scratch home, run the checks over it, and report.
 *
 * Output:
 *   0 if every check passed, 1 otherwise.
 */
int
main(void)
{
    char home[] = "/tmp/appcleaner_orphan_test.XXXXXX";
    char command[APP_MAX_PATH + 32];
    char quoted[APP_MAX_PATH * 4 + 4];

    if (mkdtemp(home) == NULL) {
        printf("could not make a scratch home\n");
        return 1;
    }
    setenv("HOME", home, 1);
    seed(home);

    test_helpers();
    test_scan(home);
    test_leftovers(home);
    test_cancel();

    /* The scratch tree is this test's own and holds nothing else. */
    if (shell_quote(home, quoted, sizeof(quoted))) {
        snprintf(command, sizeof(command), "rm -rf %s", quoted);
        if (system(command) != 0)
            printf("  note: could not remove %s\n", home);
    }

    return check_result();
}
