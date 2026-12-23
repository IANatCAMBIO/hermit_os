// overrides.m — names and icons the user gives windows.

#import <Cocoa/Cocoa.h>

#import "overrides.h"
#import "panel_view.h"
#import "prefs.h"

static NSArray<NSDictionary *>                    *gOverrideRules     = nil;
static NSMutableDictionary<NSString *, NSImage *> *gOverrideIconCache = nil;

// Rebuild the override rule list and icon cache from NSUserDefaults.
// Must be called on the main thread. Sets gOverrideRules / gOverrideIconCache
// to nil when overrides are disabled, making gf_applyOverride a no-op.
void gf_reloadOverrideRules(void) {
    if (!atomic_load(&gOverridesEnabled)) {
        gOverrideRules     = nil;
        gOverrideIconCache = nil;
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
    gOverrideRules     = [saved copy];
    gOverrideIconCache = cache;
}

// Apply the first matching override rule to ge. No-op (single nil check)
// when overrides are disabled. Matches against ge.title (the window title).
// Sets ge.appName and/or ge.image and ge.appIcon; sets ge.thumbLoaded=NO for icon overrides
// so the image renders centered at icon size rather than stretched.
void gf_applyOverride(GFEntry *ge) {
    if (!gOverrideRules) return;
    for (NSDictionary *rule in gOverrideRules) {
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
        if (name.length > 0) ge.appName = name;
        NSString *path = rule[@"iconPath"];
        if (path.length > 0) {
            NSImage *img = gOverrideIconCache[path];
            if (img) { ge.image = ge.appIcon = img; ge.thumbLoaded = NO; }
        }
        break;
    }
}
