/* windows.m — the windows of every app, by Accessibility. */

#import <Cocoa/Cocoa.h>

#import "backend.h"
#import "identity.h"
#import "mru.h"
#import "prefs.h"
#import "private_api.h"
#import "windows.h"

#include <stdlib.h>
#include <string.h>
#include <limits.h>
#include <os/lock.h>

int
gf_frontmost_pid(void)
{
    NSRunningApplication *app = [[NSWorkspace sharedWorkspace] frontmostApplication];
    return app ? (int)app.processIdentifier : 0;
}

/*
 * z_order bands. Smaller sorts closer to the front of the grid. Live windows
 * occupy 0..mru_cap-1, one slot per MRU position — gf_seed_mru_tail guarantees
 * every on-screen window has one. The rest get a band each, spaced far enough
 * apart that the within-band offset can never spill into the next one. Bands,
 * not ad-hoc constants, so that "is this ranked ahead of that" is answerable
 * by reading the list.
 */
static const int z_minimized          = 200000; /* minimized, MRU rank known */
static const int z_minimized_unranked = 300000; /* minimized, never focused */
static const int z_offscreen          = 400000; /* its app is hidden, never focused */
static const int z_windowless         = 800000; /* running app with no windows */
static const int z_unresponsive       = 900000; /* app that stopped answering AX */

static void
gf_ensure_cap(gf_window_t **buf, int *cap, int needed)
{
    if (needed <= *cap) return;
    int new_cap = *cap > 0 ? *cap : 32;
    while (new_cap < needed) new_cap *= 2;
    *buf = (gf_window_t *)realloc(*buf, new_cap * sizeof(gf_window_t));
    memset(*buf + *cap, 0, (new_cap - *cap) * sizeof(gf_window_t));
    *cap = new_cap;
}

/*
 * Pending entry: everything we collect per-window in the worker, minus the
 * final z_order. z_order is assigned in the single-threaded merge phase so
 * the global fallback_z counter stays deterministic (same ordering as the
 * pre-parallel implementation).
 */
typedef struct {
    int            pid;
    AXUIElementRef ax_ref;       /* retained +1; NULL for unresponsive placeholder */
    CGWindowID     window_id;
    char          *title;        /* malloc'd, ownership transfers to caller */
    char          *app_name;     /* malloc'd, ownership transfers to caller */
    int            minimized;
    int            on_screen;
    int            unresponsive;
    int            windowless;  /* running regular app with no windows */
    int            names_main;  /* title or identifier names the app's Cmd+0 window */
    int            parent;      /* set by gf_mark_parent_window */
    NSInteger      mru_pos;     /* NSNotFound if not in MRU */
} gf_pending_t;

typedef struct {
    gf_pending_t *items;
    int           count;
    int           cap;
} gf_slot_t;

/*
 * Per-app name of the Window menu's Cmd+0 item (Mail's "Message Viewer",
 * Calendar's "Calendar", Notes' "Library"): the command an app offers to bring
 * back its main window. Keyed by pid. A value of @"" means the app has no such
 * item; g_main_name_pending marks a lookup in flight. Read by the enumeration
 * workers concurrently, so every access holds g_main_names_lock.
 */
static NSMutableDictionary<NSNumber *, NSString *> *g_main_names;
static NSString *const g_main_name_pending = @"\x01pending";
static os_unfair_lock g_main_names_lock = OS_UNFAIR_LOCK_INIT;

/*
 * Reading a menu bar costs 15-40 ms per app, and seconds from a busy one, so
 * lookups run here, one at a time, and never on the grid-open path.
 */
static const float ax_menu_timeout = 0.5f; /* seconds */

/*
 * gf_copy_ax_children — an AX element's children, with a messaging timeout.
 *
 * Inputs:
 *   el — element to read; its messaging timeout is set to ax_menu_timeout
 *
 * Output:
 *   the AXChildren array (autoreleased), or nil when the read fails.
 */
static NSArray *
gf_copy_ax_children(AXUIElementRef el)
{
    CFTypeRef kids = NULL;

    AXUIElementSetMessagingTimeout(el, ax_menu_timeout);
    if (AXUIElementCopyAttributeValue(el, kAXChildrenAttribute, &kids) != kAXErrorSuccess) {
        return nil;
    }
    return CFBridgingRelease(kids);
}

/*
 * gf_read_main_window_name — find the title of an app's Window-menu Cmd+0 item.
 *
 * Cmd+0 is Actual Size or Default Font Size in many apps, so only the one in
 * the Window menu counts. That menu is found by what it holds rather than by
 * its localized name: it is the one with Minimize on Cmd+M. It sits near the
 * right of the menu bar, so the last three menus are checked, right to left.
 *
 * Inputs:
 *   pid — the app to read
 *
 * Output:
 *   the item's title; @"" when the menu bar was read and the Window menu has
 *   no Cmd+0 item (or there is no Window menu); nil when the menu bar could
 *   not be read, so the caller can try again later.
 */
static NSString *
gf_read_main_window_name(pid_t pid)
{
    NSArray *attrs = @[(__bridge id)kAXMenuItemCmdCharAttribute,
                       (__bridge id)kAXMenuItemCmdModifiersAttribute,
                       (__bridge id)kAXTitleAttribute];
    AXUIElementRef ax = AXUIElementCreateApplication(pid);
    CFTypeRef bar = NULL;
    NSArray *tops = nil;

    if (!ax) {
        return nil;
    }
    AXUIElementSetMessagingTimeout(ax, ax_menu_timeout);
    if (AXUIElementCopyAttributeValue(ax, kAXMenuBarAttribute, &bar) == kAXErrorSuccess && bar) {
        tops = gf_copy_ax_children((AXUIElementRef)bar);
        CFRelease(bar);
    }
    CFRelease(ax);
    if (tops.count < 2) {
        return nil;
    }

    NSInteger last = (NSInteger)tops.count - 1;
    for (NSInteger i = last; i >= 1 && i > last - 3; i--) {
        NSArray *menus = gf_copy_ax_children((__bridge AXUIElementRef)tops[i]);
        if (menus.count == 0) {
            continue;
        }
        BOOL has_minimize = NO;
        NSString *name = @"";
        for (id item in gf_copy_ax_children((__bridge AXUIElementRef)menus[0])) {
            CFArrayRef raw = NULL;
            AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)item, ax_menu_timeout);
            AXUIElementCopyMultipleAttributeValues((__bridge AXUIElementRef)item,
                (__bridge CFArrayRef)attrs, 0, &raw);
            NSArray *vals = CFBridgingRelease(raw);
            if (vals.count != attrs.count) {
                continue;
            }
            id key = vals[0], mods = vals[1], title = vals[2];
            if (![key isKindOfClass:[NSString class]] ||
                ![mods isKindOfClass:[NSNumber class]] || [mods intValue] != 0) {
                continue;   /* no shortcut, or one with more than Cmd */
            }
            if ([key isEqualToString:@"M"]) {
                has_minimize = YES;
            } else if ([key isEqualToString:@"0"] && [title isKindOfClass:[NSString class]]) {
                name = title;
            }
        }
        if (has_minimize) {
            return name;
        }
    }
    return @"";
}

/*
 * gf_main_window_name — cached Window-menu Cmd+0 title for an app.
 *
 * Safe to call from the enumeration workers. Never blocks on the app: on a
 * cache miss it starts a background lookup and returns nil, so the first
 * grid after an app is seen falls back to the age rule and later ones use
 * the name.
 *
 * Inputs:
 *   pid — the app
 *
 * Output:
 *   the item's title, @"" if the app has none, or nil if not yet known.
 */
static NSString *
gf_main_window_name(pid_t pid)
{
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    NSNumber *key = @(pid);
    NSString *name;

    dispatch_once(&once, ^{
        queue = dispatch_queue_create(GO_FISH_BUNDLE_ID ".main_names",
            dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,
                                                    QOS_CLASS_UTILITY, 0));
    });

    os_unfair_lock_lock(&g_main_names_lock);
    if (!g_main_names) {
        g_main_names = [NSMutableDictionary dictionary];
    }
    name = g_main_names[key];
    if (!name) {
        g_main_names[key] = g_main_name_pending;
    }
    os_unfair_lock_unlock(&g_main_names_lock);

    if (name == g_main_name_pending) {
        return nil;
    }
    if (name) {
        return name;
    }
    dispatch_async(queue, ^{
        NSString *found = gf_read_main_window_name(pid);
        os_unfair_lock_lock(&g_main_names_lock);
        if (g_main_names[key] == g_main_name_pending) {   /* not forgotten meanwhile */
            if (found) {
                g_main_names[key] = found;
            } else {
                [g_main_names removeObjectForKey:key];  /* retry on a later grid */
            }
        }
        os_unfair_lock_unlock(&g_main_names_lock);
    });
    return nil;
}

/*
 * gf_forget_main_window_name — drop an app's cached Cmd+0 title when it quits,
 * so a later process reusing the pid is looked up afresh.
 *
 * Inputs:
 *   pid — the app that terminated
 *
 * Output:
 *   none.
 */
void
gf_forget_main_window_name(pid_t pid)
{
    os_unfair_lock_lock(&g_main_names_lock);
    [g_main_names removeObjectForKey:@(pid)];
    os_unfair_lock_unlock(&g_main_names_lock);
}

/*
 * gf_squash — lowercase letters and digits of a string, nothing else, so that
 * "Message Viewer" and "Mail.messageViewer.window.7" can be compared.
 *
 * Inputs:
 *   str — any string, or nil
 *
 * Output:
 *   the squashed string; @"" for nil.
 */
static NSString *
gf_squash(NSString *str)
{
    NSMutableString *out = [NSMutableString stringWithCapacity:str.length];
    NSCharacterSet *keep = [NSCharacterSet alphanumericCharacterSet];

    for (NSUInteger i = 0; i < str.length; i++) {
        unichar c = [str characterAtIndex:i];
        if ([keep characterIsMember:c]) {
            [out appendString:[[NSString stringWithCharacters:&c length:1] lowercaseString]];
        }
    }
    return out;
}

/*
 * gf_window_names_main — is this the window the app's Cmd+0 item brings back?
 *
 * Two ways a window can name it:
 *   - its title is the item's name, or has it as one part of a title split
 *     by " - ", " – " or " — " ("Notes - Library" for "Library"); a plain
 *     substring is not enough, since a note called "Library books" is not
 *     the library;
 *   - its accessibility identifier contains the name once case, spaces and
 *     punctuation are dropped. Mail titles its viewer after the mailbox
 *     ("Inbox — …") but identifies it as "Mail.messageViewer.window.7",
 *     which names "Message Viewer"; its compose windows do not.
 *
 * Inputs:
 *   title      — window title, or nil
 *   identifier — window AXIdentifier, or nil
 *   name       — the app's Window-menu Cmd+0 title; nil or @"" for none
 *
 * Output:
 *   YES if the window names the main window, NO otherwise (always NO when
 *   name is empty).
 */
static BOOL
gf_window_names_main(NSString *title, NSString *identifier, NSString *name)
{
    if (name.length == 0) {
        return NO;
    }
    NSString *split = title ?: @"";
    for (NSString *sep in @[@" \u2013 ", @" \u2014 "]) {
        split = [split stringByReplacingOccurrencesOfString:sep withString:@" - "];
    }
    if ([[split componentsSeparatedByString:@" - "] containsObject:name]) {
        return YES;
    }
    NSString *squashed = gf_squash(name);
    return squashed.length > 0 && [gf_squash(identifier) containsString:squashed];
}

/*
 * gf_mark_parent_window — flag the parent window of a multi-window app.
 *
 * macOS keeps no parent link between an app's top-level windows. An app
 * that has one offers a command to bring it back: a Cmd+0 item in its Window
 * menu. Only such apps get a parent, and only a window that names that item
 * (gf_window_names_main, recorded per window as names_main) can be it. Apps
 * like Terminal, whose windows are all peers, get none. When several windows
 * name it (two Mail viewers), the oldest wins: the window server numbers
 * windows in creation order, so that is the lowest nonzero CGWindowID.
 * Nothing is marked when the app shows fewer than two windows, since a lone
 * window needs no marker, unless lone_ok says otherwise.
 *
 * Inputs:
 *   s       — one app's slot, fully populated by the enumeration worker
 *   lone_ok — nonzero to mark a window even when it is the app's only one
 *             (Mail, whose Inbox is always starred)
 *
 * Output:
 *   none; sets parent = 1 on at most one entry of s->items.
 */
static void
gf_mark_parent_window(gf_slot_t *s, int lone_ok)
{
    int named = -1;

    if (s->count < 2 && !lone_ok) {
        return;
    }
    for (int i = 0; i < s->count; i++) {
        gf_pending_t *p = &s->items[i];
        if (p->window_id == 0 || !p->names_main) {
            continue;
        }
        if (named < 0 || p->window_id < s->items[named].window_id) {
            named = i;
        }
    }
    if (named >= 0) {
        s->items[named].parent = 1;
    }
}

/*
 * copy_utf8 — a string as malloc'd UTF-8. An app can give a title cut in the
 * middle of an emoji, for which UTF8String is NULL; the broken character is
 * replaced instead.
 *
 * Inputs:
 *   text — the string, or nil
 *
 * Output:
 *   the bytes, "" for nil; the caller frees them.
 */
static char *
copy_utf8(NSString *text)
{
    const char *whole = text.UTF8String;
    if (whole != NULL) {
        return strdup(whole);
    }
    NSData *lossy = [text dataUsingEncoding:NSUTF8StringEncoding allowLossyConversion:YES];
    return strndup(lossy != nil ? lossy.bytes : "", lossy.length);
}

/*
 * Fill an app's (empty) slot with a single windowless placeholder. Used when
 * "Show apps without windows" is on and a responsive regular app turned up no
 * standard windows. Mirrors the unresponsive placeholder, but with no
 * "not responding" treatment — activating it just brings the app forward.
 * Caller guarantees s->count is 0.
 */
static void
gf_add_windowless_slot(gf_slot_t *s, NSRunningApplication *app, pid_t pid)
{
    if (app.localizedName.length == 0) return;
    if (s->cap < 1) {
        free(s->items);  /* free(NULL) is a no-op; also reclaims a calloc(0) stub */
        s->items = (gf_pending_t *)calloc(1, sizeof(gf_pending_t));
        s->cap = 1;
    }
    gf_pending_t *p = &s->items[0];
    p->pid          = (int)pid;
    p->ax_ref       = NULL;
    p->window_id    = 0;
    p->title        = copy_utf8(app.localizedName);
    p->app_name     = copy_utf8(app.localizedName);
    p->minimized    = 0;
    p->on_screen    = 0;
    p->unresponsive = 0;
    p->windowless   = 1;
    p->mru_pos      = NSNotFound;
    s->count = 1;
}

/*
 * Some apps never populate kAXWindowsAttribute. Finder is the notable one: the
 * attribute exists and reads back as an empty array (err=0, count=0) even with
 * live, focused, non-minimized windows — the real windows are only reachable as
 * AXWindow-role children of the application element. Filtering AXChildren down
 * to windows recovers them. Returns a +1 array, or NULL if the app genuinely
 * has no windows.
 */
static CFArrayRef
gf_copy_windows_from_children(AXUIElementRef ax_app)
{
    CFTypeRef kids = NULL;
    if (AXUIElementCopyAttributeValue(ax_app, kAXChildrenAttribute, &kids)
            != kAXErrorSuccess || !kids) return NULL;
    CFMutableArrayRef out =
        CFArrayCreateMutable(NULL, 0, &kCFTypeArrayCallBacks);
    CFIndex n = CFArrayGetCount((CFArrayRef)kids);
    for (CFIndex i = 0; i < n; i++) {
        AXUIElementRef c =
            (AXUIElementRef)CFArrayGetValueAtIndex((CFArrayRef)kids, i);
        CFTypeRef role_ref = NULL;
        AXUIElementCopyAttributeValue(c, kAXRoleAttribute, &role_ref);
        NSString *role = (__bridge_transfer NSString *)role_ref;
        /* AXMenuBar and AXFunctionRowTopLevelElement also live under AXChildren. */
        if ([role isEqualToString:(NSString *)kAXWindowRole])
            CFArrayAppendValue(out, c);
    }
    CFRelease(kids);
    if (CFArrayGetCount(out) == 0) { CFRelease(out); return NULL; }
    return out;
}

/*
 * gf_on_screen_windows — snapshot the on-screen window stack, front to back.
 *
 * Layer-0 windows only, so menu bars, the Dock and other chrome stay out.
 *
 * Inputs:
 *   out_index - when non-NULL, receives a win_id -> front-to-back position
 *               map (immutable, so workers can read it concurrently)
 *
 * Output:
 *   front-to-back ordered CGWindowIDs, boxed. Never NULL; empty if the
 *   window list could not be read.
 */
NSArray<NSNumber *> *
gf_on_screen_windows(
        NSDictionary<NSNumber *, NSNumber *> **out_index)
{
    NSMutableArray<NSNumber *> *ordered = [NSMutableArray array];
    NSMutableDictionary<NSNumber *, NSNumber *> *index = [NSMutableDictionary dictionary];
    CFArrayRef cg_list = CGWindowListCopyWindowInfo(
        kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements,
        kCGNullWindowID);
    if (cg_list) {
        CFIndex n = CFArrayGetCount(cg_list);
        for (CFIndex i = 0; i < n; i++) {
            NSDictionary *info = (__bridge NSDictionary *)CFArrayGetValueAtIndex(cg_list, i);
            NSNumber *layer = info[(id)kCGWindowLayer];
            if (layer.intValue != 0) continue;
            NSNumber *wid = info[(id)kCGWindowNumber];
            if (!wid || index[wid]) continue;
            index[wid] = @((int)i);
            [ordered addObject:wid];
        }
        CFRelease(cg_list);
    }
    if (out_index) *out_index = [index copy];
    return ordered;
}

/*
 * Positions in the per-window attribute request handed to
 * AXUIElementCopyMultipleAttributeValues. The result array is positional, so
 * these index both the request and the response.
 */
enum {
    win_attr_minimized = 0,
    win_attr_subrole   = 1,
    win_attr_title     = 2,
    win_attr_identifier = 3,
};

/*
 * gf_batch_value — read one slot out of a multiple-attribute-value result.
 *
 * AXUIElementCopyMultipleAttributeValues reports a per-attribute failure in
 * place rather than failing the whole request: the slot then holds kCFNull or
 * an AXValueRef wrapping an AXError. Both mean "no value", which is exactly
 * what a failed single-attribute copy would have left behind.
 *
 * Inputs:
 *   values — result array, or NULL if the batch call itself failed
 *   idx    — position of the wanted attribute in the request array
 *
 * Output:
 *   Borrowed (non-owning) reference to the value, or NULL if it is absent.
 *   The returned reference is owned by `values` and dies with it.
 */
static CFTypeRef
gf_batch_value(CFArrayRef values, CFIndex idx)
{
    if (!values || idx >= CFArrayGetCount(values)) return NULL;
    CFTypeRef v = CFArrayGetValueAtIndex(values, idx);
    if (!v || CFGetTypeID(v) == CFNullGetTypeID()) return NULL;
    if (CFGetTypeID(v) == AXValueGetTypeID() &&
        AXValueGetType((AXValueRef)v) == kAXValueAXErrorType) return NULL;
    return v;
}

/*
 * gf_batch_string — gf_batch_value for a text attribute. Apps answer with
 * whatever they like, so anything but a string is no value.
 *
 * Inputs:
 *   values — result array, or NULL if the batch call itself failed
 *   idx    — position of the wanted attribute in the request array
 *
 * Output:
 *   the string, or nil.
 */
static NSString *
gf_batch_string(CFArrayRef values, CFIndex idx)
{
    id value = (__bridge id)gf_batch_value(values, idx);
    return [value isKindOfClass:NSString.class] ? value : nil;
}

/*
 * gf_enumerate_prologue — main-thread-only preamble to a window snapshot.
 *
 * Split out from the AX fan-out because it touches g_mru, which is main-thread
 * state: gf_seed_mru_tail mutates it and gf_push_mru rewrites it from app-activation
 * notifications. The fan-out itself is thread-agnostic and reads only the two
 * immutable dictionaries produced here.
 *
 * Must be called on the main thread.
 *
 * Outputs (both +0, autoreleased, immutable and safe for concurrent reads):
 *   out_cg_index  — CGWindowID -> front-to-back index, for sort and on-screen test
 *   out_mru_index — CGWindowID -> MRU rank
 */
static void
gf_enumerate_prologue(NSDictionary<NSNumber *, NSNumber *> **out_cg_index,
                      NSDictionary<NSNumber *, NSNumber *> **out_mru_index)
{
    NSDictionary<NSNumber *, NSNumber *> *cg_index = nil;
    NSArray<NSNumber *> *on_screen = gf_on_screen_windows(&cg_index);

    /* Record anything on screen the MRU has never seen before taking the
     * snapshot below, so this pass already ranks it. Without this a window
     * created after startup and never activated from another app is absent
     * from the MRU entirely, and lands behind every stale entry in it. */
    gf_seed_mru_tail(on_screen);

    /* Snapshot MRU into a win_id -> index dict so workers can do O(1)
     * lookups without touching the mutable g_mru array (which the main
     * thread may rewrite via gf_push_mru). */
    NSMutableDictionary<NSNumber *, NSNumber *> *m =
        [NSMutableDictionary dictionaryWithCapacity:g_mru.count];
    [g_mru enumerateObjectsUsingBlock:^(NSNumber *wid, NSUInteger idx, BOOL *_) {
        m[wid] = @(idx);
    }];

    *out_cg_index  = cg_index;
    *out_mru_index = [m copy];
}

/*
 * gf_enumerate_ax — the per-app / per-window AX fan-out.
 *
 * Callable from any thread: every input is immutable and each worker owns its
 * own AXUIElementRefs and result slot.
 *
 * Inputs:
 *   filter_pid — 0 for all regular apps, otherwise only that pid's windows
 *   cg_index   — from gf_enumerate_prologue
 *   mru_index  — from gf_enumerate_prologue
 *
 * Output:
 *   malloc'd array of *out_count entries (caller frees per backend.h), or NULL
 *   when nothing matched. *out_count is set to 0 in that case.
 */
static gf_window_t *
gf_enumerate_ax(int *out_count, int filter_pid,
                NSDictionary<NSNumber *, NSNumber *> *cg_index,
                NSDictionary<NSNumber *, NSNumber *> *mru_index)
{
    *out_count = 0;
    @autoreleasepool {
        /* Filter the running-apps list down to what we'll actually query. */
        NSArray<NSRunningApplication *> *apps =
            [[NSWorkspace sharedWorkspace] runningApplications];
        NSMutableArray<NSRunningApplication *> *targets_m =
            [NSMutableArray arrayWithCapacity:apps.count];
        for (NSRunningApplication *app in apps) {
            pid_t pid = app.processIdentifier;
            if (filter_pid != 0) {
                if (pid != filter_pid) continue;
            } else if (app.activationPolicy != NSApplicationActivationPolicyRegular) {
                continue;
            }
            [targets_m addObject:app];
        }
        NSArray<NSRunningApplication *> *targets = [targets_m copy];
        NSUInteger napps = targets.count;
        if (napps == 0) return NULL;

        /* Per-app result slots. Each worker owns one slot — no sharing. */
        gf_slot_t *slots = (gf_slot_t *)calloc(napps, sizeof(gf_slot_t));

        /* Built once and read concurrently by every worker; immutable, so the
         * shared read is safe. Order matches the kWinAttr* indices. */
        NSArray *win_attrs = @[(__bridge id)kAXMinimizedAttribute,
                               (__bridge id)kAXSubroleAttribute,
                               (__bridge id)kAXTitleAttribute,
                               (__bridge id)kAXIdentifierAttribute];

        /* Parallelize the per-app AX queries. AX calls on distinct
         * AXUIElementRefs are safe to call concurrently, and each worker
         * creates its own per-app ref. dispatch_apply blocks the caller
         * until all iterations finish, so slots[] is fully populated
         * before the merge. */
        dispatch_queue_t q = dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0);
        dispatch_apply(napps, q, ^(size_t i) {
            @autoreleasepool {
                NSRunningApplication *app = targets[i];
                pid_t pid = app.processIdentifier;
                gf_slot_t *s = &slots[i];

                /* Only in the all-apps grid (filter_pid == 0) do we surface a
                 * running regular app with no windows as a placeholder tile. */
                BOOL want_windowless =
                    (filter_pid == 0) && atomic_load(&g_show_windowless_apps);

                AXUIElementRef ax_app = AXUIElementCreateApplication(pid);
                if (!ax_app) return;
                AXUIElementSetMessagingTimeout(ax_app, ax_app_timeout);

                CFArrayRef ax_wins = NULL;
                AXError err = AXUIElementCopyAttributeValue(
                    ax_app, kAXWindowsAttribute, (CFTypeRef *)&ax_wins);

                if (err == kAXErrorCannotComplete) {
                    /* Unresponsive: contribute a placeholder so the user
                     * can still see (and best-effort activate) the app. */
                    if (app.localizedName.length == 0) {
                        CFRelease(ax_app);
                        return;
                    }
                    s->items = (gf_pending_t *)calloc(1, sizeof(gf_pending_t));
                    s->cap = 1; s->count = 1;
                    gf_pending_t *p = &s->items[0];
                    p->pid          = (int)pid;
                    p->ax_ref       = NULL;
                    p->window_id    = 0;
                    p->title        = copy_utf8(app.localizedName);
                    p->app_name     = copy_utf8(app.localizedName);
                    p->minimized    = 0;
                    p->on_screen    = 1;
                    p->unresponsive = 1;
                    p->mru_pos      = NSNotFound;
                    CFRelease(ax_app);
                    return;
                }
                /* An empty or missing AXWindows list does not mean the app
                 * is windowless — see gf_copy_windows_from_children. Retry via
                 * AXChildren before concluding there is nothing to show. */
                if (err != kAXErrorSuccess || !ax_wins ||
                    CFArrayGetCount(ax_wins) == 0) {
                    if (ax_wins) CFRelease(ax_wins);
                    ax_wins = gf_copy_windows_from_children(ax_app);
                }
                if (!ax_wins) {
                    /* Responsive, and genuinely reports no windows. */
                    if (want_windowless) gf_add_windowless_slot(s, app, pid);
                    CFRelease(ax_app);
                    return;
                }

                CFIndex wc = CFArrayGetCount(ax_wins);
                s->items = (gf_pending_t *)calloc((size_t)wc, sizeof(gf_pending_t));
                s->cap   = (int)wc;

                /* Mail's parent is its Inbox viewer. Its Cmd+0 item ("Message
                 * Viewer") names every viewer window, Inbox or not, so Mail is
                 * matched by title instead and needs no menu read. */
                BOOL is_mail = [app.bundleIdentifier isEqualToString:@"com.apple.mail"];

                /* Otherwise only a multi-window app can have a parent to mark.
                 * A cache miss returns nil and starts the menu read in the
                 * background. */
                NSString *main_name = (!is_mail && wc >= 2) ? gf_main_window_name(pid) : nil;

                /* A hidden app's windows are off screen too, but wanted. */
                BOOL app_hidden = app.hidden;
                BOOL elsewhere  = NO;   /* it has windows on other Spaces */

                for (CFIndex j = 0; j < wc; j++) {
                    AXUIElementRef w = (AXUIElementRef)CFArrayGetValueAtIndex(ax_wins, j);

                    /* The timeout set on ax_app does not reach its windows:
                     * AXUIElementSetMessagingTimeout binds to the object it is
                     * called on, "not for other accessibility objects that are
                     * equal to it" (AXUIElement.h). Without this line an app
                     * that answers AXWindows and then stalls on a per-window
                     * read holds the snapshot for the global default rather
                     * than ax_app_timeout, which is the stall this budget exists
                     * to prevent. Local bookkeeping — no round trip. */
                    AXUIElementSetMessagingTimeout(w, ax_app_timeout);

                    /* One round trip for all four attributes. Asking
                     * separately costs four synchronous IPCs per window, and
                     * per-window IPC is what dominates enumeration once an app
                     * holds more than a handful of windows. */
                    CFArrayRef vals = NULL;
                    AXUIElementCopyMultipleAttributeValues(
                        w, (__bridge CFArrayRef)win_attrs, 0, &vals);

                    /* Minimized state first: minimized windows always pass
                     * the subrole filter below, since some apps return them
                     * with a non-standard (or absent) subrole once minimized. */
                    CFTypeRef min_ref = gf_batch_value(vals, win_attr_minimized);
                    BOOL minimized = min_ref && CFGetTypeID(min_ref) == CFBooleanGetTypeID()
                                     && CFBooleanGetValue((CFBooleanRef)min_ref);
                    /* ARC retains both strong locals, so they outlive the array
                     * that owns the raw values and there is one release point
                     * regardless of which filter below skips the window. */
                    NSString *subrole = gf_batch_string(vals, win_attr_subrole);
                    NSString *title   = gf_batch_string(vals, win_attr_title);
                    NSString *ident   = gf_batch_string(vals, win_attr_identifier);
                    if (vals) CFRelease(vals);

                    if (!minimized && subrole &&
                        ![subrole isEqualToString:(NSString *)kAXStandardWindowSubrole]) continue;
                    if (!title) title = @"";

                    CGWindowID win_id = 0;
                    _AXUIElementGetWindow(w, &win_id);

                    NSNumber *order   = win_id ? cg_index[@(win_id)]  : nil;
                    NSNumber *mru_idx = win_id ? mru_index[@(win_id)] : nil;
                    BOOL on_screen = (order != nil) && !minimized;

                    /* Only the current Space (of each display) is listed. A
                     * window without an ID cannot be told apart: keep it. */
                    if (win_id && !on_screen && !minimized && !app_hidden) {
                        elsewhere = YES;
                        continue;
                    }

                    if (title.length == 0 && app.localizedName.length == 0) continue;

                    NSString *display_title = title.length > 0 ? title : app.localizedName;
                    NSString *display_app   = app.localizedName ?: @"";

                    gf_pending_t *p = &s->items[s->count];
                    p->pid          = (int)pid;
                    p->ax_ref       = (AXUIElementRef)CFRetain(w);
                    p->window_id    = win_id;
                    p->title        = copy_utf8(display_title);
                    p->app_name     = copy_utf8(display_app);
                    p->minimized    = minimized ? 1 : 0;
                    p->on_screen    = on_screen  ? 1 : 0;
                    p->unresponsive = 0;
                    p->windowless   = 0;
                    p->names_main   = (is_mail ? [title hasPrefix:@"Inbox"]
                                         : gf_window_names_main(title, ident, main_name)) ? 1 : 0;
                    p->mru_pos       = mru_idx ? (NSInteger)mru_idx.unsignedIntegerValue : NSNotFound;
                    s->count++;
                }
                CFRelease(ax_wins);
                gf_mark_parent_window(s, is_mail);
                /* Had a windows attribute, but every window was filtered out
                 * (non-standard subrole, no title). Treat as windowless,
                 * unless its windows are on other Spaces. */
                if (s->count == 0 && want_windowless && !elsewhere)
                    gf_add_windowless_slot(s, app, pid);
                CFRelease(ax_app);
            }
        });

        /* Merge phase: walk slots in app order, assign z_order using the
         * global fallback_z counter. Same ordering as the pre-parallel impl. */
        int cap = 0, count = 0, fallback_z = 0;
        gf_window_t *out = NULL;
        gf_ensure_cap(&out, &cap, 32);
        for (NSUInteger i = 0; i < napps; i++) {
            gf_slot_t *s = &slots[i];
            for (int j = 0; j < s->count; j++) {
                gf_pending_t *p = &s->items[j];
                gf_ensure_cap(&out, &cap, count + 1);
                gf_window_t *e = &out[count];
                e->pid          = p->pid;
                e->ax_ref       = (void *)p->ax_ref;
                e->window_id    = p->window_id;
                e->title        = p->title;      /* ownership moves to out */
                e->app_name     = p->app_name;   /* ownership moves to out */
                e->minimized    = p->minimized;
                e->on_screen    = p->on_screen;
                e->unresponsive = p->unresponsive;
                e->windowless   = p->windowless;
                e->parent       = p->parent;

                /* Minimized windows are sunk as a group when the preference
                 * is on, but keep their recency order within that group. */
                BOOL sink_minimized = p->minimized && atomic_load(&g_minimized_last);

                int z_order;
                if (p->unresponsive) {
                    z_order = z_unresponsive + fallback_z;
                } else if (p->windowless) {
                    /* After all real windows, before unresponsive apps. */
                    z_order = z_windowless + fallback_z;
                } else if (sink_minimized) {
                    z_order = (p->mru_pos != NSNotFound)
                            ? z_minimized + (int)p->mru_pos
                            : z_minimized_unranked + fallback_z;
                } else if (p->mru_pos != NSNotFound) {
                    z_order = (int)p->mru_pos;
                } else if (p->minimized) {
                    z_order = z_minimized_unranked + fallback_z;
                } else {
                    z_order = z_offscreen + fallback_z;
                }
                e->z_order = z_order;
                e->mru_rank = p->mru_pos != NSNotFound ? (int)p->mru_pos : INT_MAX;
                fallback_z++;
                count++;
            }
            free(s->items);
        }
        free(slots);

        if (count == 0) {
            free(out);
            return NULL;
        }
        *out_count = count;
        return out;
    }
}

gf_window_t *
gf_enumerate_windows(int *out_count, int filter_pid)
{
    NSDictionary<NSNumber *, NSNumber *> *cg_index, *mru_index;
    gf_enumerate_prologue(&cg_index, &mru_index);
    return gf_enumerate_ax(out_count, filter_pid, cg_index, mru_index);
}

void
gf_enumerate_windows_async(int filter_pid, gf_enum_done_t done)
{
    NSDictionary<NSNumber *, NSNumber *> *cg_index, *mru_index;
    gf_enumerate_prologue(&cg_index, &mru_index);
    gf_enum_done_t cb = [done copy];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
        @autoreleasepool {
            int n = 0;
            gf_window_t *list = gf_enumerate_ax(&n, filter_pid, cg_index, mru_index);
            dispatch_async(dispatch_get_main_queue(), ^{ cb(list, n); });
        }
    });
}

void
gf_release(void *ax_ref)
{
    if (ax_ref) CFRelease((CFTypeRef)ax_ref);
}
