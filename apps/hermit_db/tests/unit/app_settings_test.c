/*
 * app_settings_test.c — the apps' settings in macOS's user defaults
 * (src/app_settings.h), archived with the apps' files and put back.  The
 * settings are of the sandbox's own name, which no app has; they are
 * removed at the end, but macOS keeps their file, empty.
 */

#include "check.h"
#include "app_files.h"
#include "app_settings.h"
#include "cdb.h"
#include "identity.h"

#include <CoreFoundation/CoreFoundation.h>
#include <glob.h>
#include <pwd.h>
#include <sys/stat.h>
#include <unistd.h>

/* Files, by its word, so that what is left out of its settings is tested. */
#define APP CDB_SANDBOX_SETTINGS_PREFIX "files"

/*
 * set — change one setting and have it stored.
 *
 * Inputs:
 *   key   — its name
 *   value — the text; NULL removes it
 */
static void
set(CFStringRef key, CFStringRef value)
{
    CFPreferencesSetValue(key, value, CFSTR(APP), kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    CFPreferencesSynchronize(CFSTR(APP), kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
}

/*
 * is — whether a setting has a value.
 *
 * Inputs:
 *   key   — its name
 *   value — the text; NULL for unset
 *
 * Output: true if so.
 */
static bool
is(CFStringRef key, CFStringRef value)
{
    CFPropertyListRef now = CFPreferencesCopyValue(key, CFSTR(APP), kCFPreferencesCurrentUser,
                                                   kCFPreferencesAnyHost);
    bool same = now == NULL || value == NULL ? now == value : CFEqual(now, value);
    if (now != NULL) {
        CFRelease(now);
    }
    return same;
}

/*
 * shell — whether a shell command succeeds in the test's folder.
 *
 * Inputs:
 *   path    — the database, whose folder it is
 *   command — the command
 *
 * Output: true if so.
 */
static bool
shell(const char *path, const char *command)
{
    char *line = cdb_words("cd '%.*s' && %s", (int)(strrchr(path, '/') - path), path, command);
    bool  ok   = system(line) == 0;
    free(line);
    return ok;
}

/*
 * main — run the checks.
 *
 * Output: 0 when all passed.
 */
int
main(void)
{
    const char *path = check_sandbox();
    char       *file = cdb_words("%s/Library/Preferences/" APP ".plist", getpwuid(getuid())->pw_dir);
    char       *message = NULL;
    glob_t      found;

    check(app_settings_is_app(APP) && !app_settings_is_app(CDB_SETTINGS_PREFIX "files"),
          "a sandbox has settings of its own, not the user's");
    check(!app_settings_is_app(APP ".extension") && !app_settings_is_app(CDB_SANDBOX_SETTINGS_PREFIX) &&
          !app_settings_is_app("com.apple.finder"), "one word after the prefix is an app");
    unsetenv(SHARED_DB_ENV_VAR);
    check(app_settings_is_app(CDB_SETTINGS_PREFIX "files") && !app_settings_is_app(CDB_BUNDLE_ID),
          "every app of the suite but this one");
    setenv(SHARED_DB_ENV_VAR, path, 1);

    shared_db_close(shared_db_open(path, NULL));
    set(CFSTR("kept"), CFSTR("old \u00e9"));
    set(CFSTR("removed"), CFSTR("old"));
    set(CFSTR("files.default_viewer.originals"), CFSTR("old"));
    for (int i = 0; i < 100 && access(file, F_OK) != 0; i++) {
        usleep(100000);              /* macOS writes the file when it likes */
    }
    check(access(file, F_OK) == 0 && app_settings_there(), "an app's settings are found");
    check(cdb_backup_run(cdb_shared, path, NULL, false, &message) == cdb_backup_made, "backed up");
    char *pattern = cdb_words("%.*s/backups/" APP_FILES_PREFIX "*", (int)(strrchr(path, '/') - path), path);
    check(glob(pattern, 0, NULL, &found) == 0 && found.gl_pathc == 1, "archived with the shared database");
    free(pattern);
    if (check_result() != 0) {
        return 1;
    }
    const char *archive = found.gl_pathv[0];
    check(shell(path, "mkdir out && tar -xzf backups/" APP_FILES_PREFIX "* -C out && ls out/preferences | "
                      "grep -qx '" APP ".plist' && ! grep -q originals out/preferences/*"),
          "one file for the app, without what is left out");
    check(shell(path, "test -z \"$(find . -name '*.d')\" && test $(stat -f %Lp backups/" APP_FILES_PREFIX "*) = 600"),
          "nothing left behind, and the archive is the user's alone");

    set(CFSTR("kept"), CFSTR("new"));
    set(CFSTR("removed"), NULL);
    set(CFSTR("added"), CFSTR("new"));
    set(CFSTR("files.default_viewer.originals"), CFSTR("new"));
    free(message);
    message = NULL;
    check(app_files_restore(path, archive, &message) == 0, "restored");
    check(is(CFSTR("kept"), CFSTR("old \u00e9")) && is(CFSTR("removed"), CFSTR("old")) && is(CFSTR("added"), NULL),
          "the settings are the archive's");
    check(is(CFSTR("files.default_viewer.originals"), CFSTR("new")), "what is left out stays as it was");
    check(shell(path, "grep -q added pre-restore-files-*/preferences/" APP ".plist && "
                      "test ! -e pre-restore-files-*/unpacked"), "the replaced ones are kept aside");

    check(shell(path, "echo damaged > out/preferences/" APP ".plist && tar -czf bad.tgz -C out preferences && "
                      "mkdir none && tar -czf older.tgz -C none ."), "archives to refuse and to accept");
    char *bad   = cdb_words("%.*s/bad.tgz", (int)(strrchr(path, '/') - path), path);
    char *older = cdb_words("%.*s/older.tgz", (int)(strrchr(path, '/') - path), path);
    set(CFSTR("kept"), CFSTR("new"));
    sleep(1);                        /* a pre-restore folder of its own     */
    free(message);
    message = NULL;
    check(app_files_restore(path, bad, &message) != 0 && strstr(message, "nothing was changed") != NULL &&
          is(CFSTR("kept"), CFSTR("new")), "a damaged one changes nothing");
    sleep(1);
    check(app_files_restore(path, older, NULL) == 0 && is(CFSTR("kept"), CFSTR("new")),
          "an archive without settings leaves them alone");

    set(CFSTR("kept"), NULL);
    set(CFSTR("removed"), NULL);
    set(CFSTR("files.default_viewer.originals"), NULL);
    free(message);
    free(bad);
    free(older);
    free(file);
    globfree(&found);
    return check_result();
}
