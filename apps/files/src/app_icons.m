#import "app_icons.h"
#import "util.h"
#include <CoreServices/CoreServices.h>

/* What every Hermit OS app's bundle identifier starts with. */
static NSString * const hermit_bundle_prefix = @"io.camb.hermit.";

/*
 * app_folders — the folders whose Hermit apps get their icons: the local
 * and the user Applications folders, those that exist, symlinks resolved
 * (FSEvents reports resolved paths).
 *
 * Output: the folders' URLs (possibly empty).
 */
static NSArray<NSURL *> *
app_folders(void)
{
    NSMutableArray<NSURL *> *folders = [NSMutableArray array];
    NSFileManager *fm = NSFileManager.defaultManager;
    for (NSURL *url in [fm URLsForDirectory:NSApplicationDirectory
                                  inDomains:NSLocalDomainMask | NSUserDomainMask]) {
        NSURL *resolved = url.URLByResolvingSymlinksInPath;
        BOOL is_dir = NO;
        if ([fm fileExistsAtPath:resolved.path isDirectory:&is_dir] && is_dir) {
            [folders addObject:resolved];
        }
    }
    return folders;
}

/*
 * hermit_icon_url — where a Hermit app keeps the icon it ships. Read from
 * its Info.plist on disk each time rather than through NSBundle, which
 * caches a bundle by path and so would describe the copy an install has
 * just replaced.
 *
 * Inputs:
 *   app — an .app bundle
 *
 * Output: the URL of its CFBundleIconFile .icns, or nil when the bundle
 *         is not a Hermit app or names no icon.
 */
static NSURL *
hermit_icon_url(NSURL *app)
{
    NSURL *contents = [app URLByAppendingPathComponent:@"Contents"];
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfURL:
                             [contents URLByAppendingPathComponent:@"Info.plist"]];
    NSString *ident = info[@"CFBundleIdentifier"];
    NSString *icon  = info[@"CFBundleIconFile"];
    if (![ident isKindOfClass:NSString.class] || ![ident hasPrefix:hermit_bundle_prefix] ||
        ![icon isKindOfClass:NSString.class] || icon.length == 0) {
        return nil;
    }
    if (icon.pathExtension.length == 0) icon = [icon stringByAppendingPathExtension:@"icns"];
    return [[contents URLByAppendingPathComponent:@"Resources"] URLByAppendingPathComponent:icon];
}

/*
 * update_app — gives one app its own icon as a custom icon, or takes the
 * custom icon off it, if it is a Hermit app and does not already look that
 * way. Logs what it changed and what failed.
 *
 * Inputs:
 *   app  — an .app bundle in one of the application folders
 *   give — YES to give it its icon, NO to take its custom icon off
 */
static void
update_app(NSURL *app, BOOL give)
{
    NSURL *icon_url = hermit_icon_url(app);
    if (!icon_url || files_has_custom_icon(app) == give) return;

    NSImage *icon = nil;
    if (give) {
        icon = [[NSImage alloc] initWithContentsOfURL:icon_url];
        if (!icon) {
            NSLog(@"[app_icons] %@: cannot read %@", app.path, icon_url.lastPathComponent);
            return;
        }
    }
    NSError *err = nil;
    if (files_set_custom_icon(app, icon, &err)) {
        NSLog(@"[app_icons] %@: %@", app.path, give ? @"own icon set" : @"own icon removed");
    } else {
        NSLog(@"[app_icons] %@: %@", app.path, err.localizedDescription);
    }
}

/*
 * update_folder — update_app for every .app directly in a folder.
 *
 * Inputs:
 *   folder — an application folder
 *   give   — passed to update_app
 */
static void
update_folder(NSURL *folder, BOOL give)
{
    NSArray<NSURL *> *items = [NSFileManager.defaultManager
        contentsOfDirectoryAtURL:folder includingPropertiesForKeys:nil
                         options:NSDirectoryEnumerationSkipsHiddenFiles error:nil];
    for (NSURL *item in items) {
        if ([item.pathExtension isEqualToString:@"app"]) update_app(item, give);
    }
}

/*
 * app_folder_event — FSEvents callback for the application folders, on
 * files_background_queue(). Each changed path is traced back to the app
 * directly in an application folder that it lies in (an install writes
 * deep inside the bundle), and each such app is given its icon once. A
 * change reported only at a folder itself (coalesced events, or one the
 * stream asks to rescan) updates the whole folder. Nothing happens while
 * the preference is off.
 *
 * Inputs:
 *   count — number of events
 *   paths — CFArray of CFString paths (kFSEventStreamCreateFlagUseCFTypes)
 *   (the rest unused)
 */
static void
app_folder_event(ConstFSEventStreamRef stream, void *info, size_t count, void *paths,
                 const FSEventStreamEventFlags flags[], const FSEventStreamEventId ids[])
{
    if (![NSUserDefaults.standardUserDefaults boolForKey:files_pref_hermit_app_icons]) return;

    NSArray<NSURL *> *folders = app_folders();
    NSMutableSet<NSURL *> *apps = [NSMutableSet set];
    NSMutableSet<NSURL *> *whole = [NSMutableSet set];
    for (NSString *path in (__bridge NSArray<NSString *> *)paths) {
        NSArray<NSString *> *parts = path.stringByStandardizingPath.pathComponents;
        for (NSURL *folder in folders) {
            NSArray<NSString *> *base = folder.pathComponents;
            if (parts.count < base.count ||
                ![[parts subarrayWithRange:NSMakeRange(0, base.count)] isEqualToArray:base]) {
                continue;
            }
            if (parts.count == base.count) {
                [whole addObject:folder];
            } else if ([parts[base.count].pathExtension isEqualToString:@"app"]) {
                [apps addObject:[folder URLByAppendingPathComponent:parts[base.count]]];
            }
        }
    }
    for (NSURL *folder in whole) update_folder(folder, YES);
    for (NSURL *app in apps) update_app(app, YES);
}

/*
 * watch_app_folders — starts the FSEvents stream over the application
 * folders that exist, once per process. Its events run on
 * files_background_queue(), the queue every sweep uses, so a sweep and an
 * event never race over the same bundle.
 */
static void
watch_app_folders(void)
{
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray<NSString *> *paths = [NSMutableArray array];
        for (NSURL *folder in app_folders()) [paths addObject:folder.path];
        if (paths.count == 0) return;
        FSEventStreamContext ctx = {0};
        FSEventStreamRef stream = FSEventStreamCreate(kCFAllocatorDefault, app_folder_event,
            &ctx, (__bridge CFArrayRef)paths, kFSEventStreamEventIdSinceNow, 1.0,
            kFSEventStreamCreateFlagUseCFTypes);
        if (stream) {
            FSEventStreamSetDispatchQueue(stream, files_background_queue());
            FSEventStreamStart(stream);
        }
    });
}

/*
 * files_app_icons_sync — applies files_pref_hermit_app_icons.
 * Inputs/output are documented in app_icons.h.
 */
void
files_app_icons_sync(void)
{
    static NSNumber *applied;  /* the preference as last applied; nil before the first call */

    watch_app_folders();
    BOOL want  = [NSUserDefaults.standardUserDefaults boolForKey:files_pref_hermit_app_icons];
    BOOL first = (applied == nil);
    if (!first && applied.boolValue == want) return;
    applied = @(want);
    /* Off from the start: nothing of Files' doing to take back. */
    if (first && !want) return;

    dispatch_async(files_background_queue(), ^{
        for (NSURL *folder in app_folders()) update_folder(folder, want);
    });
}
