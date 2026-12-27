/*
 * app_prefs.m — what Shepherd remembers.
 */
#import "app_prefs.h"

#import "shared_look.h"

#include "identity.h"

NSString *const pref_sidebar_width = @"sidebar_width";
NSString *const backup_dir_changed = @"backup_dir_changed";
NSString *const menu_bar_changed = @"menu_bar_changed";

static NSString *const pref_backup_dir = @"backup_dir";
static NSString *const pref_menu_bar_icon = @"menu_bar_icon";
static NSString *const pref_chart_days = @"chart_days";

/*
 * app_prefs_register — see app_prefs.h.
 */
void
app_prefs_register(void)
{
    [NSUserDefaults.standardUserDefaults registerDefaults:@{
        pref_sidebar_width : @(shared_look_sidebar_w),
        pref_chart_days : @7,
    }];
}

/*
 * app_prefs_data_path — see app_prefs.h.
 */
NSString *
app_prefs_data_path(NSString *name)
{
    return [[NSHomeDirectory() stringByAppendingPathComponent:
                @"Library/Application Support/Hermit OS/" SHEPHERD_DATA_DIR_NAME] stringByAppendingPathComponent:name];
}

/*
 * app_prefs_backup_dir — see app_prefs.h.
 */
NSString *
app_prefs_backup_dir(void)
{
    return [NSUserDefaults.standardUserDefaults stringForKey:pref_backup_dir] ?: app_prefs_data_path(@"backups");
}

/*
 * app_prefs_set_backup_dir — see app_prefs.h.
 */
void
app_prefs_set_backup_dir(NSString *dir)
{
    [NSUserDefaults.standardUserDefaults setObject:dir forKey:pref_backup_dir];
    [NSNotificationCenter.defaultCenter postNotificationName:backup_dir_changed object:nil];
}

/*
 * app_prefs_menu_bar_icon — see app_prefs.h.
 */
BOOL
app_prefs_menu_bar_icon(void)
{
    return [NSUserDefaults.standardUserDefaults boolForKey:pref_menu_bar_icon];
}

/*
 * app_prefs_set_menu_bar_icon — see app_prefs.h.
 */
void
app_prefs_set_menu_bar_icon(BOOL icon)
{
    [NSUserDefaults.standardUserDefaults setBool:icon forKey:pref_menu_bar_icon];
    [NSNotificationCenter.defaultCenter postNotificationName:menu_bar_changed object:nil];
}

/*
 * app_prefs_chart_days — see app_prefs.h.
 */
NSInteger
app_prefs_chart_days(void)
{
    return [NSUserDefaults.standardUserDefaults integerForKey:pref_chart_days];
}

/*
 * app_prefs_set_chart_days — see app_prefs.h.
 */
void
app_prefs_set_chart_days(NSInteger days)
{
    [NSUserDefaults.standardUserDefaults setInteger:days forKey:pref_chart_days];
}
