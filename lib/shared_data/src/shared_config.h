/*
 * shared_config.h — an app's settings file: one group of key=value lines
 * (the ini format GLib's GKeyFile reads and writes), held in memory and
 * written through on every change.  Plain C, and nothing of the database.
 *
 * Used on one thread.
 */

#ifndef SHARED_CONFIG_H
#define SHARED_CONFIG_H

#include <stdbool.h>

typedef struct shared_config shared_config;

/*
 * shared_config_open — load a settings file.  A missing one is empty.
 *
 * One that cannot be read (a bad hand edit) is moved aside, as
 * "<path>.bad-<time>", never overwritten: it may hold settings the user
 * wants back.  If it cannot be moved it is left alone, and changes made in
 * this session are not saved.
 *
 * Inputs:
 *   path  — the file; its folder must exist for changes to be saved
 *   group — the group the settings are in, without brackets
 *
 * Output:
 *   the settings (shared_config_close); never NULL.
 */
shared_config *shared_config_open(const char *path, const char *group);

/*
 * shared_config_close — free the settings.  Every change is already saved.
 *
 * Inputs:
 *   config — the settings, or NULL
 */
void shared_config_close(shared_config *config);

/*
 * shared_config_problem — why the file was not loaded, for the user.
 *
 * Inputs:
 *   config — the settings
 *
 * Output:
 *   the message, or NULL when it loaded or did not exist (borrowed).
 */
const char *shared_config_problem(const shared_config *config);

/*
 * shared_config_get — one setting.
 *
 * Inputs:
 *   config — the settings, or NULL (nothing is set)
 *   key    — its name
 *
 * Output:
 *   the value (free), or NULL when it is unset or empty.
 */
char *shared_config_get(const shared_config *config, const char *key);

/*
 * shared_config_set — change one setting, and save the file.  An unchanged
 * value saves nothing.  A failed save is written to stderr; the value in
 * memory changes all the same.
 *
 * Inputs:
 *   config — the settings, or NULL (nothing is done)
 *   key    — its name
 *   value  — the new value, any UTF-8 text; NULL removes the setting
 */
void shared_config_set(shared_config *config, const char *key, const char *value);

/*
 * shared_config_hold, shared_config_release — save several changes at once:
 * between the two, changes are kept in memory, and the release saves them.
 * Pairs nest.
 *
 * Inputs:
 *   config — the settings, or NULL (nothing is done)
 */
void shared_config_hold(shared_config *config);
void shared_config_release(shared_config *config);

#endif /* SHARED_CONFIG_H */
