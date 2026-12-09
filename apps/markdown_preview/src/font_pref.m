#import "font_pref.h"

NSString *const font_pref_did_change_notification = @"markdown_preview.font_did_change";

/* Preference keys. Both are written and removed together. */
static NSString *const pref_family = @"markdown_preview.font_family";
static NSString *const pref_size   = @"markdown_preview.font_size";

/*
 * post_change — tell open windows the stored font changed.
 */
static void
post_change(void)
{
    [NSNotificationCenter.defaultCenter postNotificationName:font_pref_did_change_notification
                                                      object:nil];
}

/*
 * font_pref_family — see font_pref.h.
 */
NSString *
font_pref_family(void)
{
    return [NSUserDefaults.standardUserDefaults stringForKey:pref_family];
}

/*
 * font_pref_set — see font_pref.h.
 */
void
font_pref_set(NSString *family, double size)
{
    /* setObject:nil would remove the key, silently resetting the font
     * instead of storing one; a caller with no family wants font_pref_reset. */
    if (family == nil) {
        return;
    }
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults setObject:family forKey:pref_family];
    [defaults setDouble:size forKey:pref_size];
    post_change();
}

/*
 * font_pref_reset — see font_pref.h.
 */
void
font_pref_reset(void)
{
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults removeObjectForKey:pref_family];
    [defaults removeObjectForKey:pref_size];
    post_change();
}

/*
 * font_pref_script — see font_pref.h.
 */
NSString *
font_pref_script(void)
{
    NSString *family = font_pref_family();
    double size = [NSUserDefaults.standardUserDefaults doubleForKey:pref_size];
    NSArray *args = @[family != nil ? (id)family : (id)NSNull.null, @(size)];
    NSData *json = [NSJSONSerialization dataWithJSONObject:args options:0 error:NULL];
    NSString *text = [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding];
    return [NSString stringWithFormat:@"set_font(...%@)", text];
}
