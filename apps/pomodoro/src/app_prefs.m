/*
 * app_prefs.m — see app_prefs.h.
 */
#import "app_prefs.h"

NSString *const app_prefs_changed = @"app_prefs_changed";

static NSString *const pref_do_not_disturb = @"do_not_disturb";
static NSString *const pref_ticking = @"ticking";
static NSString *const pref_tasks = @"tasks";
static NSString *const pref_task = @"task";

/*
 * set — store an option and say so.
 *
 * Inputs:
 *   key — which
 *   on  — the choice
 */
static void
set(NSString *key, BOOL on)
{
    [NSUserDefaults.standardUserDefaults setBool:on forKey:key];
    [NSNotificationCenter.defaultCenter postNotificationName:app_prefs_changed object:nil];
}

/* app_prefs_do_not_disturb — see app_prefs.h. */
BOOL
app_prefs_do_not_disturb(void)
{
    return [NSUserDefaults.standardUserDefaults boolForKey:pref_do_not_disturb];
}

/* app_prefs_ticking — see app_prefs.h. */
BOOL
app_prefs_ticking(void)
{
    return [NSUserDefaults.standardUserDefaults boolForKey:pref_ticking];
}

/* app_prefs_tasks — see app_prefs.h. */
BOOL
app_prefs_tasks(void)
{
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;

    return [defaults objectForKey:pref_tasks] == nil || [defaults boolForKey:pref_tasks];
}

/* app_prefs_set_do_not_disturb — see app_prefs.h. */
void
app_prefs_set_do_not_disturb(BOOL on)
{
    set(pref_do_not_disturb, on);
}

/* app_prefs_set_ticking — see app_prefs.h. */
void
app_prefs_set_ticking(BOOL on)
{
    set(pref_ticking, on);
}

/* app_prefs_set_tasks — see app_prefs.h. */
void
app_prefs_set_tasks(BOOL on)
{
    set(pref_tasks, on);
}

/* app_prefs_task — see app_prefs.h. */
int64_t
app_prefs_task(void)
{
    return [NSUserDefaults.standardUserDefaults integerForKey:pref_task];
}

/* app_prefs_set_task — see app_prefs.h. */
void
app_prefs_set_task(int64_t ident)
{
    [NSUserDefaults.standardUserDefaults setInteger:ident forKey:pref_task];
}
