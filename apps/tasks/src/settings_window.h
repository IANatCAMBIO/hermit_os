#import <Cocoa/Cocoa.h>
#include "task_app.h"

/*
 * settings_window — the Settings window, the apps' one (shared_settings.h),
 * with five sections: Appearance, New Tasks (the default tags, Quick
 * Task's system-wide shortcut), Notifications, Cleanup and Calendar.
 * The database itself — its health, its fingerprint, its backups — is
 * Hermit OS Database Manager's (hermit_db.app), not shown here.
 *
 * Every control is write-through: a change lands in the config at once
 * (task_config.h) and there is no OK or Apply.  A setting that changes
 * what the task pane shows is followed by task_app_notify_tasks, and the
 * panes re-read their settings on every refresh — so Settings never needs
 * to reach into another window.
 *
 * The module owns its one window: created on first open, released when it
 * closes.
 *
 * Behavioural reference: docs/porting/gtk_reference/settings_window.c.
 * Main thread only.
 */

/*
 * tasks_settings_window_open — show the Settings window, or bring the
 * existing one to the front.
 *
 * Inputs:
 *   app — the application context (its open database is what the
 *         Database section describes)
 */
void tasks_settings_window_open(TaskApp *app);
