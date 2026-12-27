/* ===========================================================================
 * app_settings.h — the settings the apps keep in macOS's user defaults
 *
 * Every app of the suite but this one: Files' bookmarks, go_fish's rules,
 * Solitaire's scores, where the windows were.  An app is known by its
 * settings' name, CDB_SETTINGS_PREFIX and one word, so a new one needs no
 * change here.  A run on a sandbox database (HERMIT_SHARED_DB) sees only
 * CDB_SANDBOX_SETTINGS_PREFIX's, never the user's own.
 *
 * They are read and written through the preferences system, which holds
 * them in memory: the files it keeps are not to be copied or replaced.
 *
 * Left out, both ways: what describes this Mac or leads to a secret rather
 * than being a choice (left_out in app_settings.c).
 * =========================================================================== */

#ifndef APP_SETTINGS_H
#define APP_SETTINGS_H

#include <stdbool.h>

/*
 * app_settings_is_app — whether settings of this name are an app's that is
 * looked after here.
 *
 * Inputs:
 *   domain — the settings' name, which is the app's bundle identifier
 *
 * Output: true if so.
 */
bool app_settings_is_app(const char *domain);

/*
 * app_settings_there — whether any app has settings.
 *
 * Output: true if so.
 */
bool app_settings_there(void);

/*
 * app_settings_export — write each app's settings to a folder, as
 * <bundle identifier>.plist (XML), readable by the user alone.
 *
 * Inputs:
 *   folder — made here; must not exist
 *   err    — receives the reason on failure
 *
 * Output: 0, or -1 on failure.
 */
int app_settings_export(const char *folder, char **err);

/*
 * app_settings_import — make the apps' settings those in a folder.  An app
 * without a file there keeps its own.  Every file is read before anything is
 * changed, and the settings there now are first exported.  The apps must
 * not be running: one would write its own back.
 *
 * Inputs:
 *   folder — app_settings_export's
 *   aside  — the folder for what is replaced; must not exist
 *   err    — receives the reason on failure
 *
 * Output: 0, or -1 on failure.
 */
int app_settings_import(const char *folder, const char *aside, char **err);

/*
 * app_settings_discard — delete an exported folder.
 *
 * Inputs:
 *   folder — app_settings_export's; one that is not there is ignored
 */
void app_settings_discard(const char *folder);

#endif /* APP_SETTINGS_H */
