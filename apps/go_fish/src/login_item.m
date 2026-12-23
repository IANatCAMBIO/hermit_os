/* login_item.m — starting at login. */

#import <Cocoa/Cocoa.h>
#import <CoreServices/CoreServices.h>   /* LSSharedFileList */

#import "backend.h"

#include <stdlib.h>
#include <limits.h>
#include <mach-o/dyld.h>

/*
 * =========================================================================
 * Login-item management ("Start at boot")
 * =========================================================================
 *
 * We add/remove go_fish from the per-user Login Items list — the same list
 * System Settings > General > Login Items shows and the "+" button populates.
 * This is the LSSharedFileList session list: deprecated since 10.11 but still
 * a working programmatic path (SMAppService is the modern alternative). The
 * build passes -Wno-deprecated-declarations so these calls compile clean.
 *
 * We register the *.app bundle* rather than the inner Mach-O executable.
 * LaunchServices runs a .app directly at login, with no window. A bare Unix
 * binary, by contrast, has no LaunchServices opener, so macOS hosts it in
 * Terminal.app — that's the stray terminal window users saw before. When
 * go_fish is run loose (development, before `make app`), there is no bundle
 * to register and we fall back to the executable path so the toggle still
 * functions, terminal window and all.
 */

/*
 * Resolve the running binary's absolute path. _NSGetExecutablePath may
 * return a path with .. or symlinks; realpath flattens it so the login item
 * holds a stable, canonical reference.
 */
static NSString *
gf_current_executable_path(void)
{
    char buf[PATH_MAX];
    uint32_t size = sizeof(buf);
    if (_NSGetExecutablePath(buf, &size) != 0) return nil;
    char resolved[PATH_MAX];
    if (realpath(buf, resolved) != NULL) {
        return [NSString stringWithUTF8String:resolved];
    }
    return [NSString stringWithUTF8String:buf];
}

/*
 * The path we actually register as a login item: the enclosing .app bundle
 * when we're running from one, otherwise the bare executable. Detected
 * structurally — an executable at <X>.app/Contents/MacOS/<exe> means the
 * bundle root is <X>.app.
 */
static NSString *
gf_login_item_path(void)
{
    NSString *exe = gf_current_executable_path();
    if (exe.length == 0) return exe;
    NSString *macos_dir = [exe stringByDeletingLastPathComponent];         /* .../Contents/MacOS */
    NSString *contents  = [macos_dir stringByDeletingLastPathComponent];   /* .../Contents */
    NSString *app_root  = [contents stringByDeletingLastPathComponent];    /* .../<X>.app */
    if ([[macos_dir lastPathComponent] isEqualToString:@"MacOS"] &&
        [[contents lastPathComponent] isEqualToString:@"Contents"] &&
        [[app_root pathExtension] isEqualToString:@"app"]) {
        return app_root;
    }
    return exe;
}

static NSURL *
gf_login_item_url(void)
{
    NSString *p = gf_login_item_path();
    if (p.length == 0) return nil;
    return [NSURL fileURLWithPath:p];
}

/*
 * Find the login-item entry whose resolved path equals target_path. Returns a
 * retained LSSharedFileListItemRef (caller CFReleases) or NULL. `list` is
 * borrowed. We match on the resolved filesystem path rather than the item's
 * display name so a stale entry pointing at a different binary location
 * doesn't masquerade as ours.
 */
static LSSharedFileListItemRef
gf_copy_login_item_matching(LSSharedFileListRef list,
                            NSString *target_path)
{
    UInt32 seed = 0;
    CFArrayRef items = LSSharedFileListCopySnapshot(list, &seed);
    if (!items) return NULL;
    LSSharedFileListItemRef match = NULL;
    for (CFIndex i = 0; i < CFArrayGetCount(items); i++) {
        LSSharedFileListItemRef item =
            (LSSharedFileListItemRef)CFArrayGetValueAtIndex(items, i);
        CFURLRef cf_url = LSSharedFileListItemCopyResolvedURL(
            item, kLSSharedFileListNoUserInteraction
                | kLSSharedFileListDoNotMountVolumes, NULL);
        if (!cf_url) continue;
        NSString *item_path = [(__bridge_transfer NSURL *)cf_url path];
        if ([item_path isEqualToString:target_path]) {
            match = (LSSharedFileListItemRef)CFRetain(item);
            break;
        }
    }
    CFRelease(items);
    return match;
}

int
gf_is_login_item_installed(void)
{
    NSString *path = gf_login_item_path();
    if (path.length == 0) return 0;
    LSSharedFileListRef list =
        LSSharedFileListCreate(NULL, kLSSharedFileListSessionLoginItems, NULL);
    if (!list) return 0;
    LSSharedFileListItemRef item = gf_copy_login_item_matching(list, path);
    int found = item ? 1 : 0;
    if (item) CFRelease(item);
    CFRelease(list);
    return found;
}

int
gf_install_login_item(void)
{
    NSURL *url = gf_login_item_url();
    if (!url) {
        fprintf(stderr, "go_fish: could not determine path for login item\n");
        return -1;
    }
    LSSharedFileListRef list =
        LSSharedFileListCreate(NULL, kLSSharedFileListSessionLoginItems, NULL);
    if (!list) {
        fprintf(stderr, "go_fish: could not open the Login Items list\n");
        return -1;
    }
    /* Idempotent: if our binary is already registered, treat as success. */
    LSSharedFileListItemRef existing = gf_copy_login_item_matching(list, url.path);
    if (existing) {
        CFRelease(existing);
        CFRelease(list);
        return 0;
    }
    LSSharedFileListItemRef added = LSSharedFileListInsertItemURL(
        list, kLSSharedFileListItemLast, NULL, NULL,
        (__bridge CFURLRef)url, NULL, NULL);
    int rc = added ? 0 : -1;
    if (added) CFRelease(added);
    CFRelease(list);
    if (rc == 0) {
        fprintf(stderr, "go_fish: added login item %s — takes effect on next login.\n",
                url.path.UTF8String);
    } else {
        fprintf(stderr, "go_fish: failed to add login item\n");
    }
    return rc;
}

int
gf_uninstall_login_item(void)
{
    NSString *path = gf_login_item_path();
    if (path.length == 0) return -1;
    LSSharedFileListRef list =
        LSSharedFileListCreate(NULL, kLSSharedFileListSessionLoginItems, NULL);
    if (!list) {
        fprintf(stderr, "go_fish: could not open the Login Items list\n");
        return -1;
    }
    LSSharedFileListItemRef item = gf_copy_login_item_matching(list, path);
    int rc = 0;
    if (item) {
        OSStatus s = LSSharedFileListItemRemove(list, item);
        CFRelease(item);
        if (s != noErr) {
            fprintf(stderr, "go_fish: failed to remove login item (status %d)\n", (int)s);
            rc = -1;
        } else {
            fprintf(stderr, "go_fish: removed login item %s\n", path.UTF8String);
        }
    }
    /* Not present == already uninstalled == success. */
    CFRelease(list);
    return rc;
}
