#include "apps.h"
#include "util.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>

#define MAX_APPS 4096

/*
 * strip_val — extract the value from an mdls output line like:
 *   kMDItemDisplayName = "Foo.app"
 * Writes the unquoted value into out.
 */
static void
strip_val(const char *line, char *out, size_t out_len)
{
    const char *eq = strstr(line, " = ");
    if (!eq) {
        out[0] = '\0';
        return;
    }
    const char *val = eq + 3;
    while (*val == ' ' || *val == '"')
        val++;
    snprintf(out, out_len, "%s", val);
    size_t tlen = strlen(out);
    while (tlen > 0 &&
           (out[tlen - 1] == '\n' || out[tlen - 1] == '"' ||
            out[tlen - 1] == ' ' || out[tlen - 1] == '\r'))
        out[--tlen] = '\0';
}

/*
 * The Spotlight attributes read for each bundle.  mdls prints them in this
 * order (its own, alphabetical) and prints every one it was asked for, as
 * "(null)" when the bundle has no value, so a repeated attribute name marks
 * the start of the next bundle's record.  That is what lets one mdls call
 * cover many bundles: without it a scan of every app on the disk would be
 * several hundred subprocesses.
 */
static const char *MDLS_ATTRS[] = {
    "kMDItemCFBundleIdentifier",
    "kMDItemDisplayName",
    "kMDItemLogicalSize",
    "kMDItemVersion",
};
#define MDLS_ATTR_COUNT ((int)(sizeof(MDLS_ATTRS) / sizeof(MDLS_ATTRS[0])))

/* Bundles per mdls call.  The command line stays far inside ARG_MAX. */
#define MDLS_CHUNK 64

/*
 * store_attr — copy one parsed mdls value into the right app_info_t field.
 *
 * Inputs:  info  — record being filled
 *          attr  — index into MDLS_ATTRS
 *          line  — the raw mdls output line
 * Output:  none.
 */
static void
store_attr(app_info_t *info, int attr, const char *line)
{
    char tmp[APP_MAX_PATH];

    switch (attr) {
    case 0:
        strip_val(line, info->bundle_id, sizeof(info->bundle_id));
        if (strcmp(info->bundle_id, "(null)") == 0)
            info->bundle_id[0] = '\0';
        break;
    case 1: {
        strip_val(line, info->name, sizeof(info->name));
        size_t nlen = strlen(info->name);

        if (nlen > 4 && strcmp(info->name + nlen - 4, ".app") == 0)
            info->name[nlen - 4] = '\0';
        break;
    }
    case 2:
        strip_val(line, tmp, sizeof(tmp));
        info->bundle_size = atoll(tmp);
        break;
    default:
        strip_val(line, info->version, sizeof(info->version));
        if (strcmp(info->version, "(null)") == 0)
            info->version[0] = '\0';
        break;
    }
}

/*
 * read_app_info — read Spotlight metadata for up to n bundles in one mdls
 * call.  Records come back in the order the paths were given, so they are
 * matched up positionally.  mdls stops at the first path it cannot read.
 *
 * Inputs:  paths — n bundle paths, none containing a newline
 *          n     — number of paths, at most MDLS_CHUNK
 *          info  — array of n records, fully overwritten
 * Output:  the number of records read; those after it hold only their path.
 */
static int
read_app_info(char (*paths)[APP_MAX_PATH], int n, app_info_t *info)
{
    size_t cap = (size_t)n * (APP_MAX_PATH * 4 + 8) + 256;
    char *cmd = malloc(cap);
    char quoted[APP_MAX_PATH * 4 + 4];
    size_t len = 0;
    int attr_seen[MDLS_ATTR_COUNT];
    int seen_count = 0;
    int index = -1;

    for (int i = 0; i < n; i++) {
        memset(&info[i], 0, sizeof(info[i]));
        snprintf(info[i].path, sizeof(info[i].path), "%s", paths[i]);
    }
    if (!cmd)
        return 0;

    len += (size_t)snprintf(cmd + len, cap - len, "mdls");
    for (int i = 0; i < MDLS_ATTR_COUNT; i++)
        len += (size_t)snprintf(cmd + len, cap - len, " -name %s", MDLS_ATTRS[i]);
    for (int i = 0; i < n; i++) {
        if (!shell_quote(paths[i], quoted, sizeof(quoted)))
            break;
        len += (size_t)snprintf(cmd + len, cap - len, " %s", quoted);
    }
    snprintf(cmd + len, cap - len, " 2>/dev/null");

    FILE *fp = popen(cmd, "r");
    free(cmd);
    if (!fp)
        return 0;

    memset(attr_seen, 0, sizeof(attr_seen));

    char line[1024];
    while (fgets(line, sizeof(line), fp)) {
        int attr = -1;

        for (int i = 0; i < MDLS_ATTR_COUNT && attr < 0; i++) {
            if (strncmp(line, MDLS_ATTRS[i], strlen(MDLS_ATTRS[i])) == 0)
                attr = i;
        }
        if (attr < 0)
            continue;
        if (attr_seen[attr]) {
            memset(attr_seen, 0, sizeof(attr_seen));
            seen_count = 0;
        }
        if (seen_count == 0 && ++index >= n)
            break;
        attr_seen[attr] = 1;
        seen_count++;
        store_attr(&info[index], attr, line);
    }
    pclose(fp);
    return index < n ? index + 1 : n;
}

/*
 * load_app_info — read Spotlight metadata for up to n bundles, going on
 * after each one mdls cannot read (an app removed since it was found).
 * That one keeps empty fields and is dropped by the caller's checks.
 *
 * Inputs:  paths — n bundle paths, none containing a newline
 *          n     — number of paths, at most MDLS_CHUNK
 *          info  — array of n records, fully overwritten
 * Output:  none.
 */
static void
load_app_info(char (*paths)[APP_MAX_PATH], int n, app_info_t *info)
{
    for (int done = 0; done < n; done++)    /* the ++ is the unreadable one */
        done += read_app_info(paths + done, n - done, info + done);
}

/*
 * app_info_usable — decide whether a loaded record should be listed.
 *
 * Inputs:  info          — loaded record
 *          include_apple — 0 to reject com.apple.* bundles
 *          include_stubs — 0 to reject appcleaner stub placeholders
 *          scope         — APPS_SCOPE_*; STANDARD also requires a bundle ID,
 *                          which leaves out system frameworks and helper
 *                          bundles
 * Output:  1 to keep the record, 0 to drop it.
 */
int
app_is_stub(const char *app_path)
{
    char marker[APP_MAX_PATH];
    struct stat st;

    snprintf(marker, sizeof(marker), "%s/" APP_STUB_MARKER, app_path);
    return stat(marker, &st) == 0;
}

static int
app_info_usable(const app_info_t *info, int include_apple, int include_stubs, int scope)
{
    if (info->name[0] == '\0')
        return 0;
    if (scope == APPS_SCOPE_STANDARD && info->bundle_id[0] == '\0')
        return 0;
    if (!include_apple && strncmp(info->bundle_id, "com.apple.", 10) == 0)
        return 0;
    if (!include_stubs && app_is_stub(info->path))
        return 0;
    return 1;
}

/*
 * app_bundle_paths — run an mdfind query and collect the top-level .app paths
 * it returns.
 *
 * Inputs:  predicate — raw mdfind query string
 *          scope_arg — extra mdfind arguments (-onlyin ...), or ""
 *          paths     — filled with up to max paths
 *          max       — capacity of paths
 * Output:  number of paths collected.
 */
static int
app_bundle_paths(const char *predicate, const char *scope_arg,
                 char (*paths)[APP_MAX_PATH], int max)
{
    char quoted[2100];
    char cmd[APP_MAX_PATH + sizeof(quoted) + 128];
    int n = 0;

    if (!shell_quote(predicate, quoted, sizeof(quoted)))
        return 0;
    snprintf(cmd, sizeof(cmd), "mdfind %s %s 2>/dev/null", scope_arg, quoted);

    FILE *fp = popen(cmd, "r");
    if (!fp)
        return 0;

    char path[APP_MAX_PATH];
    while (fgets(path, sizeof(path), fp) && n < max) {
        size_t plen = strlen(path);
        if (plen > 0 && path[plen - 1] == '\n')
            path[--plen] = '\0';
        if (plen == 0)
            continue;

        /*
         * Skip nested bundles (e.g. helper apps inside another .app).
         * A top-level bundle has exactly one ".app" occurrence in its path.
         */
        const char *p = path;
        int app_count = 0;
        while ((p = strstr(p, ".app")) != NULL) {
            app_count++;
            p += 4;
        }
        if (app_count > 1)
            continue;

        snprintf(paths[n++], APP_MAX_PATH, "%s", path);
    }
    pclose(fp);
    return n;
}

app_info_t *
apps_discover(int *count, int include_apple, int include_stubs, int scope)
{
    const char *predicate = "kMDItemContentType == 'com.apple.application-bundle'";
    const char *home = getenv("HOME");
    char scope_arg[APP_MAX_PATH + 64] = "";
    char quoted[APP_MAX_PATH * 4 + 4];
    char (*paths)[APP_MAX_PATH] = malloc(MAX_APPS * APP_MAX_PATH);
    app_info_t *apps = malloc(MAX_APPS * sizeof(app_info_t));
    app_info_t loaded[MDLS_CHUNK];
    int found, n = 0;

    if (!paths || !apps) {
        free(paths);
        free(apps);
        return NULL;
    }

    if (scope == APPS_SCOPE_STANDARD) {
        if (!shell_quote(home ? home : "", quoted, sizeof(quoted))) {
            free(paths);
            free(apps);
            return NULL;
        }
        snprintf(scope_arg, sizeof(scope_arg), "-onlyin /Applications -onlyin %s/Applications", quoted);
    }
    found = app_bundle_paths(predicate, scope_arg, paths, MAX_APPS);

    for (int base = 0; base < found; base += MDLS_CHUNK) {
        int batch = found - base < MDLS_CHUNK ? found - base : MDLS_CHUNK;

        load_app_info(&paths[base], batch, loaded);
        for (int i = 0; i < batch && n < MAX_APPS; i++) {
            if (app_info_usable(&loaded[i], include_apple, include_stubs, scope))
                apps[n++] = loaded[i];
        }
    }
    free(paths);

    *count = n;
    return apps;
}

void
apps_free(app_info_t *apps)
{
    free(apps);
}

app_info_t *
app_find_direct(const char *query, int include_apple)
{
    /*
     * Strip characters that would break single-quoted shell embedding.
     * Bundle IDs and app names never contain these legitimately.
     */
    char safe[APP_MAX_BUNDLE];
    size_t j = 0;
    for (size_t i = 0; query[i] && j < sizeof(safe) - 1; i++) {
        char c = query[i];
        if (c == '\'' || c == '"' || c == '\\' || c == '\n' || c == '\r')
            continue;
        safe[j++] = c;
    }
    safe[j] = '\0';

    /*
     * Tried in order of how sure the match is: exact bundle ID, exact display
     * name, then any display name containing the query.  All case-insensitive.
     */
    const char *forms[] = {
        "kMDItemCFBundleIdentifier == '%s'cd",
        "kMDItemDisplayName == '%s.app'cd",
        "kMDItemDisplayName == '*%s*'cd",
    };
    char (*paths)[APP_MAX_PATH] = malloc(MDLS_CHUNK * APP_MAX_PATH);
    app_info_t *result = malloc(sizeof(app_info_t));

    if (!paths || !result) {
        free(paths);
        free(result);
        return NULL;
    }

    for (size_t form = 0; form < sizeof(forms) / sizeof(forms[0]); form++) {
        char pred[512];
        int found;

        snprintf(pred, sizeof(pred), forms[form], safe);
        strncat(pred, " && kMDItemContentType == 'com.apple.application-bundle'",
                sizeof(pred) - strlen(pred) - 1);
        found = app_bundle_paths(pred, "", paths, MDLS_CHUNK);
        if (found == 0)
            continue;

        app_info_t loaded[MDLS_CHUNK];

        load_app_info(paths, found, loaded);
        for (int i = 0; i < found; i++) {
            if (app_info_usable(&loaded[i], include_apple, 1, APPS_SCOPE_STANDARD)) {
                *result = loaded[i];
                free(paths);
                return result;
            }
        }
    }
    free(paths);
    free(result);
    return NULL;
}

app_info_t *
app_find(app_info_t *apps, int count, const char *query)
{
    /* Exact bundle ID. */
    for (int i = 0; i < count; i++) {
        if (strcasecmp(apps[i].bundle_id, query) == 0)
            return &apps[i];
    }
    /* Exact name. */
    for (int i = 0; i < count; i++) {
        if (strcasecmp(apps[i].name, query) == 0)
            return &apps[i];
    }
    /* Substring name match. */
    for (int i = 0; i < count; i++) {
        if (str_icontains(apps[i].name, query))
            return &apps[i];
    }
    return NULL;
}

int
app_team_id(const char *path, char *out, size_t out_len)
{
    char quoted[APP_MAX_PATH * 4 + 4];
    char cmd[sizeof(quoted) + 64];

    if (!shell_quote(path, quoted, sizeof(quoted)))
        return 0;
    snprintf(cmd, sizeof(cmd),
             "codesign -dv --verbose=4 %s 2>&1 | grep ^TeamIdentifier",
             quoted);

    FILE *fp = popen(cmd, "r");
    if (!fp)
        return 0;

    char line[256];
    int found = 0;
    if (fgets(line, sizeof(line), fp)) {
        char *eq = strchr(line, '=');
        if (eq) {
            eq++;
            size_t len = strlen(eq);
            while (len > 0 &&
                   (eq[len - 1] == '\n' || eq[len - 1] == ' '))
                eq[--len] = '\0';
            snprintf(out, out_len, "%s", eq);
            found = 1;
        }
    }
    pclose(fp);
    return found;
}
