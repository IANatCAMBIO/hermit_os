/* ===========================================================================
 * app_settings.c — the settings the apps keep in macOS's user defaults (see
 * app_settings.h)
 * =========================================================================== */

#include "app_settings.h"
#include "cdb.h"
#include "identity.h"

#include <CoreFoundation/CoreFoundation.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <pwd.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define SETTINGS_SUFFIX ".plist"

/* More apps than there will be; what bounds one listing.                   */
#define APPS_MAX 64

/* The settings that are never copied nor put back.                         */
static const struct {
    const char *app;                 /* the word after the prefix           */
    CFStringRef key;
} left_out[] = {
    /* Whether Files has taken Finder's place on this Mac, and what macOS was
     * set to before: an old copy would undo the wrong thing.               */
    { "files", CFSTR("files.default_viewer") },
    { "files", CFSTR("files.default_viewer.originals") },
    /* Which key file opens which password database.                        */
    { "vault", CFSTR("RememeberdKeysForDatabases") },
};

/*
 * settings_prefix — what the names of the settings looked after start with.
 *
 * Output: the prefix; the sandbox's when the database is one.
 */
static const char *
settings_prefix(void)
{
    const char *sandbox = getenv(SHARED_DB_ENV_VAR);
    return sandbox != NULL && sandbox[0] != '\0' ? CDB_SANDBOX_SETTINGS_PREFIX : CDB_SETTINGS_PREFIX;
}

/*
 * app_settings_is_app — see app_settings.h.
 */
bool
app_settings_is_app(const char *domain)
{
    const char *prefix = settings_prefix();
    size_t      len    = strlen(prefix);
    return strncmp(domain, prefix, len) == 0 && domain[len] != '\0' && strpbrk(domain + len, "./") == NULL
           && strcmp(domain, CDB_BUNDLE_ID) != 0;
}

/*
 * list_apps — the apps with a settings file in a folder.
 *
 * Inputs:
 *   folder — the folder
 *   apps   — receives their bundle identifiers (free each)
 *
 * Output: how many; -1 with errno set when the folder cannot be read.
 */
static int
list_apps(const char *folder, char *apps[APPS_MAX])
{
    int  count = 0;
    DIR *dir   = opendir(folder);
    if (dir == NULL) {
        return -1;
    }
    for (struct dirent *e; count < APPS_MAX && (e = readdir(dir)) != NULL; ) {
        char *suffix = strrchr(e->d_name, '.');
        if (suffix == NULL || strcmp(suffix, SETTINGS_SUFFIX) != 0) {
            continue;
        }
        *suffix = '\0';
        if (app_settings_is_app(e->d_name)) {
            apps[count++] = strdup(e->d_name);
        }
    }
    closedir(dir);
    return count;
}

/*
 * list_live — the apps that have settings now.
 *
 * Inputs:
 *   apps — as list_apps
 *
 * Output: as list_apps.
 */
static int
list_live(char *apps[APPS_MAX])
{
    struct passwd *user = getpwuid(getuid());
    if (user == NULL) {
        errno = ENOENT;
        return -1;
    }
    char *folder = cdb_words("%s/Library/Preferences", user->pw_dir);
    int   count  = list_apps(folder, apps);
    int   why    = errno;
    free(folder);
    errno = why;
    return count;
}

/*
 * free_apps — free a listing.
 *
 * Inputs:
 *   apps  — list_apps'
 *   count — how many; -1 is none
 */
static void
free_apps(char *apps[APPS_MAX], int count)
{
    for (int i = 0; i < count; i++) {
        free(apps[i]);
    }
}

/*
 * without_left_out — settings without those that are never copied.
 *
 * Inputs:
 *   app      — the bundle identifier
 *   settings — its settings
 *
 * Output: a new dictionary.
 */
static CFMutableDictionaryRef
without_left_out(const char *app, CFDictionaryRef settings)
{
    CFMutableDictionaryRef kept = CFDictionaryCreateMutableCopy(NULL, 0, settings);
    const char            *word = app + strlen(settings_prefix());
    for (size_t i = 0; i < sizeof left_out / sizeof *left_out; i++) {
        if (strcmp(word, left_out[i].app) == 0) {
            CFDictionaryRemoveValue(kept, left_out[i].key);
        }
    }
    return kept;
}

/*
 * live_settings — an app's settings as they are now, but for those left out.
 *
 * Inputs:
 *   app — the bundle identifier
 *
 * Output: a new dictionary.
 */
static CFMutableDictionaryRef
live_settings(const char *app)
{
    CFStringRef            name = CFStringCreateWithCString(NULL, app, kCFStringEncodingUTF8);
    CFDictionaryRef        all  = CFPreferencesCopyMultiple(NULL, name, kCFPreferencesCurrentUser,
                                                            kCFPreferencesAnyHost);
    CFMutableDictionaryRef kept = without_left_out(app, all);
    CFRelease(all);
    CFRelease(name);
    return kept;
}

/*
 * write_settings — settings to a new file, for the user alone.
 *
 * Inputs:
 *   file     — the file; must not exist
 *   settings — the settings
 *
 * Output: 0, or -1 with errno set.
 */
static int
write_settings(const char *file, CFDictionaryRef settings)
{
    CFDataRef data = CFPropertyListCreateData(NULL, settings, kCFPropertyListXMLFormat_v1_0, 0, NULL);
    if (data == NULL) {
        errno = EINVAL;
        return -1;
    }
    int   fd  = open(file, O_WRONLY | O_CREAT | O_EXCL, 0600);
    FILE *out = fd >= 0 ? fdopen(fd, "wb") : NULL;
    int   rc  = -1;
    if (out != NULL) {
        size_t len = (size_t)CFDataGetLength(data);
        bool   all = fwrite(CFDataGetBytePtr(data), 1, len, out) == len;
        rc = fclose(out) == 0 && all ? 0 : -1;
    }
    CFRelease(data);
    return rc;
}

/*
 * read_settings — the settings in a file.
 *
 * Inputs:
 *   file — the file
 *
 * Output: a new dictionary; NULL when it cannot be read or holds none.
 */
static CFDictionaryRef
read_settings(const char *file)
{
    CFURLRef url = CFURLCreateFromFileSystemRepresentation(NULL, (const UInt8 *)file, (CFIndex)strlen(file), false);
    CFReadStreamRef   in    = CFReadStreamCreateWithFile(NULL, url);
    CFPropertyListRef plist = NULL;
    if (CFReadStreamOpen(in)) {
        plist = CFPropertyListCreateWithStream(NULL, in, 0, kCFPropertyListImmutable, NULL, NULL);
        CFReadStreamClose(in);
    }
    CFRelease(in);
    CFRelease(url);
    if (plist != NULL && CFGetTypeID(plist) != CFDictionaryGetTypeID()) {
        CFRelease(plist);
        plist = NULL;
    }
    return plist;
}

/*
 * app_settings_there — see app_settings.h.
 */
bool
app_settings_there(void)
{
    char *apps[APPS_MAX];
    int   count = list_live(apps);
    bool  there = false;
    for (int i = 0; i < count && !there; i++) {
        CFDictionaryRef settings = live_settings(apps[i]);
        there = CFDictionaryGetCount(settings) > 0;    /* macOS can leave an empty file */
        CFRelease(settings);
    }
    free_apps(apps, count);
    return there;
}

/*
 * app_settings_export — see app_settings.h.
 */
int
app_settings_export(const char *folder, char **err)
{
    char *apps[APPS_MAX];
    int   count = list_live(apps);
    int   rc    = count >= 0 ? mkdir(folder, 0700) : -1;
    for (int i = 0; i < count && rc == 0; i++) {
        CFDictionaryRef settings = live_settings(apps[i]);
        char           *file     = cdb_words("%s/%s" SETTINGS_SUFFIX, folder, apps[i]);
        rc = CFDictionaryGetCount(settings) > 0 ? write_settings(file, settings) : 0;
        free(file);
        CFRelease(settings);
    }
    if (rc != 0) {
        cdb_take_message(err, cdb_words("the apps' settings could not be copied: %s", strerror(errno)));
    }
    free_apps(apps, count);
    return rc;
}

/*
 * replace_settings — make an app's settings these, but for those left out,
 * which stay as they are.
 *
 * Inputs:
 *   app      — the bundle identifier
 *   settings — the settings to have
 *
 * Output: 0, or -1 when macOS did not take them.
 */
static int
replace_settings(const char *app, CFDictionaryRef settings)
{
    CFStringRef            name   = CFStringCreateWithCString(NULL, app, kCFStringEncodingUTF8);
    CFMutableDictionaryRef wanted = without_left_out(app, settings);
    CFMutableDictionaryRef now    = live_settings(app);
    CFIndex                count  = CFDictionaryGetCount(now);
    const void           **keys   = calloc((size_t)count + 1, sizeof *keys);
    CFDictionaryGetKeysAndValues(now, keys, NULL);
    CFMutableArrayRef gone = CFArrayCreateMutable(NULL, 0, &kCFTypeArrayCallBacks);
    for (CFIndex i = 0; i < count; i++) {
        if (!CFDictionaryContainsKey(wanted, keys[i])) {
            CFArrayAppendValue(gone, keys[i]);
        }
    }
    CFPreferencesSetMultiple(wanted, gone, name, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    int rc = CFPreferencesSynchronize(name, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) ? 0 : -1;
    CFRelease(gone);
    free(keys);
    CFRelease(now);
    CFRelease(wanted);
    CFRelease(name);
    return rc;
}

/*
 * app_settings_import — see app_settings.h.
 */
int
app_settings_import(const char *folder, const char *aside, char **err)
{
    char           *apps[APPS_MAX];
    CFDictionaryRef settings[APPS_MAX] = { NULL };
    int             count = list_apps(folder, apps);
    int             rc    = count >= 0 ? 0 : -1;
    if (rc != 0) {
        cdb_take_message(err, cdb_words("The settings cannot be read: %s.", strerror(errno)));
    }
    for (int i = 0; i < count && rc == 0; i++) {
        char *file = cdb_words("%s/%s" SETTINGS_SUFFIX, folder, apps[i]);
        settings[i] = read_settings(file);
        free(file);
        if (settings[i] == NULL) {
            cdb_take_message(err, cdb_words("The settings of %s in the archive are damaged; nothing was changed.",
                                            apps[i]));
            rc = -1;
        }
    }
    if (rc == 0 && count > 0) {
        rc = app_settings_export(aside, err);
    }
    for (int i = 0; i < count && rc == 0; i++) {
        rc = replace_settings(apps[i], settings[i]);
        if (rc != 0) {
            cdb_take_message(err, cdb_words("macOS did not take the settings of %s.  All as they were before are "
                                            "in %s.", apps[i], aside));
        }
    }
    for (int i = 0; i < count; i++) {
        if (settings[i] != NULL) {
            CFRelease(settings[i]);
        }
    }
    free_apps(apps, count);
    return rc;
}

/*
 * app_settings_discard — see app_settings.h.
 */
void
app_settings_discard(const char *folder)
{
    char *apps[APPS_MAX];
    int   count = list_apps(folder, apps);
    for (int i = 0; i < count; i++) {
        char *file = cdb_words("%s/%s" SETTINGS_SUFFIX, folder, apps[i]);
        unlink(file);
        free(file);
    }
    free_apps(apps, count);
    rmdir(folder);
}
