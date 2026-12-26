/*
 * app_prefs.m — what Drives remembers.
 */
#import "app_prefs.h"

static NSString *const pref_notify = @"notify_stuck";

/*
 * app_prefs_register — see app_prefs.h.
 */
void
app_prefs_register(void)
{
    [NSUserDefaults.standardUserDefaults registerDefaults:@{ pref_notify : @YES }];
}

/*
 * app_prefs_notify — see app_prefs.h.
 */
BOOL
app_prefs_notify(void)
{
    return [NSUserDefaults.standardUserDefaults boolForKey:pref_notify];
}

/*
 * app_prefs_set_notify — see app_prefs.h.
 */
void
app_prefs_set_notify(BOOL notify)
{
    [NSUserDefaults.standardUserDefaults setBool:notify forKey:pref_notify];
}
