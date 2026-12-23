/* overrides.m — names and icons the user gives windows. */

#import <Cocoa/Cocoa.h>

#import "overrides.h"
#import "panel_view.h"
#import "prefs.h"

static NSArray<NSDictionary *>                    *g_override_rules      = nil;
static NSMutableDictionary<NSString *, NSImage *> *g_override_icon_cache = nil;

/*
 * Rebuild the override rule list and icon cache from NSUserDefaults.
 * Must be called on the main thread. Sets g_override_rules / g_override_icon_cache
 * to nil when overrides are disabled, making gf_apply_override a no-op.
 */
void
gf_reload_override_rules(void)
{
    if (!atomic_load(&g_overrides_enabled)) {
        g_override_rules      = nil;
        g_override_icon_cache = nil;
        return;
    }
    NSArray *saved = [[NSUserDefaults standardUserDefaults]
        arrayForKey:@"OverrideRules"] ?: @[];
    NSMutableDictionary *cache = [NSMutableDictionary dictionary];
    for (NSDictionary *rule in saved) {
        NSString *path = rule[@"iconPath"];
        if (path.length > 0 && !cache[path]) {
            NSImage *img = [[NSImage alloc] initWithContentsOfFile:path];
            if (img) cache[path] = img;
        }
    }
    g_override_rules      = [saved copy];
    g_override_icon_cache = cache;
}

/*
 * Apply the first matching override rule to ge. No-op (single nil check)
 * when overrides are disabled. Matches against ge.title (the window title).
 * Sets ge.app_name and/or ge.image and ge.app_icon; sets ge.thumb_loaded=NO for icon overrides
 * so the image renders centered at icon size rather than stretched.
 */
void
gf_apply_override(gf_entry *ge)
{
    if (!g_override_rules) return;
    for (NSDictionary *rule in g_override_rules) {
        NSString *match = rule[@"matchString"];
        if (match.length == 0) continue;
        BOOL hit;
        if ([rule[@"matchType"] isEqualToString:@"exact"]) {
            hit = [ge.title isEqualToString:match];
        } else {
            hit = [ge.title rangeOfString:match
                                  options:NSCaseInsensitiveSearch].location != NSNotFound;
        }
        if (!hit) continue;
        NSString *name = rule[@"displayName"];
        if (name.length > 0) ge.app_name = name;
        NSString *path = rule[@"iconPath"];
        if (path.length > 0) {
            NSImage *img = g_override_icon_cache[path];
            if (img) { ge.image = ge.app_icon = img; ge.thumb_loaded = NO; }
        }
        break;
    }
}
