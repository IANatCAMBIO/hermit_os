#import <Cocoa/Cocoa.h>

/*
 * font_pref — the body font the preview is drawn with, stored in
 * NSUserDefaults and shared by every window.
 *
 * The default is not kept here: it lives in the viewer page's stylesheet
 * (--body_font / --body_size in resources/viewer.html), because the macOS UI
 * font can only be named as the CSS keyword -apple-system, which has no
 * NSFont equivalent. "No font chosen" is therefore stored as the absence of
 * the preference, and font_pref_family returns nil for it.
 */

/* Posted (no object) when the stored font changes, so open windows restyle. */
extern NSString *const font_pref_did_change_notification;

/*
 * font_pref_family — the chosen font family.
 *
 * Output:
 *   The family name, or nil when no font has been chosen and the
 *   stylesheet's default applies.
 */
NSString *font_pref_family(void);

/*
 * font_pref_set — store a font and tell open windows about it.
 *
 * Inputs:
 *   family — font family name, must not be nil
 *   size   — body size in points, used as CSS px
 */
void font_pref_set(NSString *family, double size);

/*
 * font_pref_reset — forget the chosen font, so the stylesheet's default
 * applies again, and tell open windows about it.
 */
void font_pref_reset(void);

/*
 * font_pref_script — JavaScript that applies the stored font to a loaded
 * viewer page. Cheap enough to prepend to every render: two defaults reads
 * and a short format, no font enumeration.
 *
 * Output:
 *   A single set_font(…) call, without a trailing semicolon.
 */
NSString *font_pref_script(void);
