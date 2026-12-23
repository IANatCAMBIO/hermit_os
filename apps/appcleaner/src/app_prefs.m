/*
 * app_prefs.m — what AppCleaner remembers.
 */
#import "app_prefs.h"

#include "look.h"
#include "scan.h"

NSString *const pref_list_mode    = @"list_mode";
NSString *const pref_sensitivity  = @"sensitivity";
NSString *const pref_ask_claude   = @"ask_claude";
NSString *const pref_leave_stub   = @"leave_stub";
NSString *const pref_review_width = @"confirm_width";
NSString *const pref_orphan_width = @"orphan_width";

static const int default_sensitivity = SCAN_SENSITIVITY_ENHANCED;

/*
 * app_prefs_register — see app_prefs.h.
 */
void
app_prefs_register(void)
{
    [NSUserDefaults.standardUserDefaults registerDefaults:@{
        pref_list_mode : @YES,
        pref_sensitivity : @(default_sensitivity),
        pref_ask_claude : @YES,
        pref_leave_stub : @NO,
        pref_review_width : @(look_review_w),
        pref_orphan_width : @(look_orphan_w),
    }];
}

/*
 * app_prefs_sensitivity — see app_prefs.h.
 */
int
app_prefs_sensitivity(void)
{
    NSInteger level = [NSUserDefaults.standardUserDefaults integerForKey:pref_sensitivity];

    return level < SCAN_SENSITIVITY_STRICT || level > SCAN_SENSITIVITY_DEEP ? default_sensitivity : (int)level;
}
