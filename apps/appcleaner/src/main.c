#include "apps.h"
#include "clean.h"
#include "disk.h"
#include "scan.h"
#include "stub.h"
#include "util.h"

#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

static int g_execute      = 0;
static int g_sensitivity  = SCAN_SENSITIVITY_STRICT;
static int g_top          = 20;
static int g_json         = 0;
static int g_show_apple   = 0;
static int g_stub         = 0;

static void
usage(const char *prog)
{
    fprintf(stderr,
        "Usage: %s <command> [options] [args]\n\n"
        "Commands:\n"
        "  list                 List installed apps with bundle sizes\n"
        "  inspect <app>[,...]  Show app bundle + all matched auxiliary files\n"
        "  remove  <app>[,...]  Remove app and auxiliary files (dry-run by default)\n"
        "  stub    <app.app>[,...]\n"
        "                       Place an inert placeholder at the given path\n"
        "  caches               Analyze cache directories\n"
        "  logs                 Analyze log directories\n"
        "  du [path]            Disk usage breakdown (default: ~/)\n\n"
        "Options:\n"
        "  --execute, -x        Actually delete (default is always dry-run)\n"
        "  --sensitivity=N      1=strict (default)  2=enhanced  3=deep\n"
        "  --top=N              Limit du output to top N entries (default 20)\n"
        "  --json               JSON output (list command only)\n"
        "  --apple              Include Apple built-in apps (excluded by default)\n"
        "  --stub               After removal, place an inert placeholder .app\n"
        "                       at the same path to block policy re-installation\n",
        prog);
}

static void
parse_opts(int argc, char **argv)
{
    for (int i = 2; i < argc; i++) {
        if (strcmp(argv[i], "--execute") == 0 ||
            strcmp(argv[i], "-x") == 0) {
            g_execute = 1;
        } else if (strncmp(argv[i], "--sensitivity=", 14) == 0) {
            g_sensitivity = atoi(argv[i] + 14);
            if (g_sensitivity < 1) g_sensitivity = 1;
            if (g_sensitivity > 3) g_sensitivity = 3;
        } else if (strncmp(argv[i], "--top=", 6) == 0) {
            g_top = atoi(argv[i] + 6);
        } else if (strcmp(argv[i], "--json") == 0) {
            g_json = 1;
        } else if (strcmp(argv[i], "--apple") == 0) {
            g_show_apple = 1;
        } else if (strcmp(argv[i], "--stub") == 0) {
            g_stub = 1;
        }
    }
}

/* Return the first non-flag argument after the command word. */
static const char *
first_arg(int argc, char **argv)
{
    for (int i = 2; i < argc; i++) {
        if (argv[i][0] != '-')
            return argv[i];
    }
    return NULL;
}

/*
 * for_each_app_arg — run fn once per entry in a comma-separated list.
 *
 * Inputs:
 *   list — comma-separated app names, bundle IDs or paths, e.g.
 *          "Slack, com.tinyspeck.slackmacgap,Zoom". Whitespace around
 *          each entry is trimmed and empty entries are skipped.
 *   fn   — per-entry handler, called with a NUL-terminated entry
 *
 * Output:
 *   None. Entries are processed in order; a failure in one entry does
 *   not stop the rest. Prints an error and returns if memory runs out.
 */
static void
for_each_app_arg(const char *list, void (*fn)(const char *))
{
    char *buf = strdup(list);
    if (!buf) {
        fprintf(stderr, "Out of memory\n");
        return;
    }

    char *save = NULL;
    for (char *tok = strtok_r(buf, ",", &save); tok;
         tok = strtok_r(NULL, ",", &save)) {
        while (isspace((unsigned char)*tok))
            tok++;
        char *end = tok + strlen(tok);
        while (end > tok && isspace((unsigned char)end[-1]))
            *--end = '\0';
        if (*tok)
            fn(tok);
    }

    free(buf);
}

static void
cmd_list(void)
{
    fprintf(stderr, "Discovering installed apps...\n");
    int count;
    app_info_t *apps = apps_discover(&count, g_show_apple, g_stub, APPS_SCOPE_STANDARD);
    if (!apps) {
        fprintf(stderr, "Failed to discover apps\n");
        return;
    }

    if (g_json) {
        printf("[\n");
        for (int i = 0; i < count; i++) {
            printf("  {\"name\":\"%s\",\"bundle_id\":\"%s\","
                   "\"version\":\"%s\",\"size\":%lld,"
                   "\"path\":\"%s\"}%s\n",
                   apps[i].name, apps[i].bundle_id, apps[i].version,
                   (long long)apps[i].bundle_size, apps[i].path,
                   i < count - 1 ? "," : "");
        }
        printf("]\n");
    } else {
        printf("\n%-40s %-10s  %-50s  %s\n", "App", "Size", "Bundle ID", "Path");
        printf("%-40s %-10s  %-50s  %s\n",
               "----------------------------------------",
               "----------",
               "--------------------------------------------------",
               "----------------------------------------");
        for (int i = 0; i < count; i++) {
            char sz[32];
            format_bytes(apps[i].bundle_size, sz, sizeof(sz));
            printf("%-40s %-10s  %-50s  %s\n",
                   apps[i].name, sz, apps[i].bundle_id, apps[i].path);
        }
        printf("\n%d apps\n", count);
    }

    apps_free(apps);
}

/*
 * inspect_one — print one app's bundle details and matched auxiliary files.
 *
 * Inputs:
 *   query — app name, bundle ID or substring, must not be NULL
 *
 * Output:
 *   None. Reports "App not found" on stderr when the lookup fails.
 */
static void
inspect_one(const char *query)
{
    fprintf(stderr, "Inspecting %s...\n", query);
    app_info_t *app = app_find_direct(query, g_show_apple);
    if (!app) {
        fprintf(stderr, "App not found: %s\n", query);
        return;
    }

    /* Spotlight may not index kMDItemLogicalSize; compute it when missing. */
    if (app->bundle_size == 0)
        app->bundle_size = dir_size(app->path);

    char sz[32];
    format_bytes(app->bundle_size, sz, sizeof(sz));
    printf("\nApp:       %s\n", app->name);
    printf("Bundle ID: %s\n", app->bundle_id);
    printf("Version:   %s\n", app->version);
    printf("Size:      %s\n", sz);
    printf("Path:      %s\n", app->path);

    fprintf(stderr, "\nScanning for auxiliary files (sensitivity=%d)...\n",
            g_sensitivity);
    leftover_list_t *leftovers = scan_leftovers(app, g_sensitivity);

    if (!leftovers || leftovers->count == 0) {
        printf("\nNo auxiliary files found.\n");
    } else {
        char total[32];
        format_bytes(leftovers->total_size, total, sizeof(total));
        printf("\nAuxiliary files: %d item(s), %s\n\n", leftovers->count, total);
        for (int i = 0; i < leftovers->count; i++) {
            char isz[32];
            format_bytes(leftovers->items[i].size, isz, sizeof(isz));
            printf("  %8s  %s\n", isz, leftovers->items[i].path);
        }
    }

    scan_free(leftovers);
    free(app);
}

/*
 * stub_one — place an inert placeholder bundle at a path that is now empty.
 *
 * Inputs:
 *   app_path — target .app path, must not already exist
 *
 * Output:
 *   None. Refuses (with a message on stderr) if the path already exists.
 */
static void
stub_one(const char *app_path)
{
    struct stat st;
    if (stat(app_path, &st) == 0) {
        fprintf(stderr, "stub: path already exists: %s\n", app_path);
        return;
    }

    /* Derive display name from the path: strip directory and .app suffix. */
    const char *slash = strrchr(app_path, '/');
    const char *base  = slash ? slash + 1 : app_path;
    char name[APP_MAX_NAME];
    snprintf(name, sizeof(name), "%s", base);
    size_t nlen = strlen(name);
    if (nlen > 4 && strcmp(name + nlen - 4, ".app") == 0)
        name[nlen - 4] = '\0';

    /* Try to read the original plist values (works if app is partially present). */
    char bundle_id[APP_MAX_BUNDLE];
    char version[APP_MAX_VERSION];
    char plist_path[APP_MAX_PATH];
    snprintf(plist_path, sizeof(plist_path), "%s/Contents/Info.plist", app_path);
    if (!stub_plist_read_key(plist_path, "CFBundleIdentifier",
                             bundle_id, sizeof(bundle_id))) {
        /* Fall back to a generic ID derived from the lowercased name. */
        snprintf(bundle_id, sizeof(bundle_id), "com.appcleaner.stub.%s", name);
        for (char *p = bundle_id; *p; p++) {
            if (*p >= 'A' && *p <= 'Z') *p += 32;
            else if (*p == ' ')         *p  = '-';
        }
    }
    if (!stub_plist_read_key(plist_path, "CFBundleVersion",
                             version, sizeof(version)))
        snprintf(version, sizeof(version), "1");

    fprintf(stderr, "Placing stub for %s at %s...\n", name, app_path);
    stub_create(app_path, name, bundle_id, version);
}

/*
 * remove_one — remove one app and its auxiliary files (dry-run unless
 * --execute), optionally leaving a stub in place of the bundle.
 *
 * Inputs:
 *   query — app name, bundle ID or substring, must not be NULL
 *
 * Output:
 *   None. With --execute, clean_remove() asks for confirmation per app,
 *   so declining one app does not affect the others in a list.
 */
static void
remove_one(const char *query)
{
    fprintf(stderr, g_execute ? "Removing %s...\n" : "Removing %s - Dry Run...\n",
            query);
    app_info_t *app = app_find_direct(query, g_show_apple);
    if (!app) {
        fprintf(stderr, "App not found: %s\n", query);
        return;
    }

    if (app->bundle_size == 0)
        app->bundle_size = dir_size(app->path);

    /*
     * Read plist values now, while the app still exists on disk.
     * Falls back to mdls-derived values already in app_info_t.
     */
    char stub_bundle_id[APP_MAX_BUNDLE];
    char stub_version[APP_MAX_VERSION];
    char plist_path[APP_MAX_PATH];
    snprintf(plist_path, sizeof(plist_path), "%s/Contents/Info.plist", app->path);
    if (!stub_plist_read_key(plist_path, "CFBundleIdentifier",
                             stub_bundle_id, sizeof(stub_bundle_id)))
        snprintf(stub_bundle_id, sizeof(stub_bundle_id), "%s", app->bundle_id);
    if (!stub_plist_read_key(plist_path, "CFBundleVersion",
                             stub_version, sizeof(stub_version)))
        snprintf(stub_version, sizeof(stub_version), "%s", app->version);

    fprintf(stderr, "Scanning for auxiliary files (sensitivity=%d)...\n",
            g_sensitivity);
    leftover_list_t *leftovers = scan_leftovers(app, g_sensitivity);
    if (!leftovers) {
        fprintf(stderr, "Scan failed\n");
        free(app);
        return;
    }

    clean_remove(app, leftovers, g_execute);

    if (g_execute && g_stub) {
        struct stat st;
        if (stat(app->path, &st) != 0)
            stub_create(app->path, app->name, stub_bundle_id, stub_version);
        else
            fprintf(stderr,
                    "stub: bundle still exists at %s, skipping stub\n",
                    app->path);
    }

    scan_free(leftovers);
    free(app);
}

/*
 * cmd_per_app — dispatch a per-app command over a comma-separated argument.
 *
 * Inputs:
 *   argc, argv — full program arguments; the first non-flag argument after
 *                the command word is the comma-separated app list
 *   usage_line — message printed when no app list was given
 *   fn         — per-app handler (inspect_one, remove_one, stub_one)
 *
 * Output:
 *   None.
 */
static void
cmd_per_app(int argc, char **argv, const char *usage_line,
            void (*fn)(const char *))
{
    const char *list = first_arg(argc, argv);
    if (!list) {
        fprintf(stderr, "%s\n", usage_line);
        return;
    }
    for_each_app_arg(list, fn);
}

int
main(int argc, char **argv)
{
    if (argc < 2) {
        usage(argv[0]);
        return 1;
    }

    parse_opts(argc, argv);
    const char *cmd = argv[1];

    if (strcmp(cmd, "list") == 0) {
        cmd_list();
    } else if (strcmp(cmd, "inspect") == 0) {
        cmd_per_app(argc, argv, "Usage: appcleaner inspect <app>[,<app>...]",
                    inspect_one);
    } else if (strcmp(cmd, "remove") == 0) {
        cmd_per_app(argc, argv,
                    "Usage: appcleaner remove <app>[,<app>...] [--execute]",
                    remove_one);
    } else if (strcmp(cmd, "stub") == 0) {
        cmd_per_app(argc, argv,
                    "Usage: appcleaner stub <app.app>[,<app.app>...]",
                    stub_one);
    } else if (strcmp(cmd, "caches") == 0) {
        disk_caches(g_execute);
    } else if (strcmp(cmd, "logs") == 0) {
        disk_logs(g_execute);
    } else if (strcmp(cmd, "du") == 0) {
        const char *path = first_arg(argc, argv);
        disk_usage(path ? path : "~/", g_top);
    } else {
        fprintf(stderr, "Unknown command: %s\n\n", cmd);
        usage(argv[0]);
        return 1;
    }

    return 0;
}
