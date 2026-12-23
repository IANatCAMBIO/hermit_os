/*
 * session.m — see session.h.
 */

#import "session.h"
#import "look.h"

#include "browser_paths.h"

/* The file's format; a file with another number is not restored.          */
static const NSInteger session_version = 1;

@interface browser_session ()
@property (nonatomic, copy) NSString *path;
@property (nonatomic, strong) NSData *written;            /* the bytes last handed to the queue */
@property (nonatomic, strong) dispatch_queue_t queue;     /* the writes, in order, off the main thread */
@property (nonatomic, copy) NSString *mark;                 /* session_mark when the tabs were last put together */
@property (nonatomic, assign) CFAbsoluteTime built_at;     /* when that was */
@property (nonatomic, assign) BOOL finished;              /* finish ran: no more writes */
@end

/*
 * session_groups — the ordinary tabs as windows, front to back, each its
 * tabs in tab-bar order.  NSApp's ordered windows give the front-to-back
 * order of the windows on screen (a group's background tabs are ordered
 * out); the open tabs are walked after them so a group with no window on
 * screen (minimised, hidden) is kept too.  A tab whose window is closing
 * (its web view gone) is left out.
 *
 * Output:
 *   the groups; each a non-empty array of controllers.
 */
static NSArray<NSArray<browser_window *> *> *
session_groups(void)
{
    NSMutableArray<NSWindow *> *order = [NSApp.orderedWindows mutableCopy];
    for (browser_window *tab in [browser_window all_windows]) {
        [order addObject:tab.window];
    }
    NSMutableArray<NSArray<browser_window *> *> *groups = [NSMutableArray array];
    NSHashTable<NSWindow *> *seen = [NSHashTable weakObjectsHashTable];
    for (NSWindow *window in order) {
        if ([seen containsObject:window]) {
            continue;
        }
        NSArray<NSWindow *> *members = window.tabGroup.windows.count > 0 ? window.tabGroup.windows : @[window];
        NSMutableArray<browser_window *> *tabs = [NSMutableArray array];
        for (NSWindow *member in members) {
            [seen addObject:member];
            browser_window *tab = [member.windowController isKindOfClass:browser_window.class] ? member.windowController : nil;
            if (tab != nil && !tab.is_private && tab.web_view != nil) {
                [tabs addObject:tab];
            }
        }
        if (tabs.count > 0) {
            [groups addObject:tabs];
        }
    }
    return groups;
}

/*
 * selected_tab — which of a window's tabs is shown.
 *
 * Inputs:
 *   group — the tabs, at least one
 *
 * Output:
 *   its index; 0 when it is not among them (a tab closing).
 */
static NSUInteger
selected_tab(NSArray<browser_window *> *group)
{
    NSWindow  *shown = group.firstObject.window.tabGroup.selectedWindow ?: group.firstObject.window;
    NSUInteger at    = [group indexOfObject:shown.windowController];
    return at != NSNotFound ? at : 0;
}

/*
 * session_mark — a line per window and tab that differs whenever a window
 * or tab came, went or moved, or a tab went to another page.  It costs far
 * less than the file's contents, for which WebKit writes out every tab.
 *
 * Inputs:
 *   groups — session_groups
 *
 * Output:
 *   the text.
 */
static NSString *
session_mark(NSArray<NSArray<browser_window *> *> *groups)
{
    NSMutableString *mark = [NSMutableString string];
    for (NSArray<browser_window *> *group in groups) {
        [mark appendFormat:@"%@ %lu\n", NSStringFromRect(group[selected_tab(group)].window.frame), (unsigned long)selected_tab(group)];
        for (browser_window *tab in group) {
            WKBackForwardList *list = tab.web_view.backForwardList;
            [mark appendFormat:@"\t%@ %lu %lu %@\n", tab.current_url, (unsigned long)list.backList.count,
                               (unsigned long)list.forwardList.count, tab.web_view.title];
        }
    }
    return mark;
}

/*
 * session_bytes — the session file's contents for the open tabs.
 *
 * Inputs:
 *   groups — session_groups
 *
 * Output:
 *   the JSON, keys sorted so the same tabs always give the same bytes.
 */
static NSData *
session_bytes(NSArray<NSArray<browser_window *> *> *groups)
{
    NSMutableArray *windows = [NSMutableArray array];
    for (NSArray<browser_window *> *group in groups) {
        NSMutableArray *tabs = [NSMutableArray array];
        for (browser_window *tab in group) {
            NSDictionary<NSString *, id> *entry = [tab session_entry];
            NSMutableDictionary *saved = [@{@"url": entry[@"url"] ?: @"", @"title": entry[@"title"] ?: @""} mutableCopy];
            NSData *state = entry[@"state"];
            if (state.length > 0) {
                saved[@"state"] = [state base64EncodedStringWithOptions:0];
            }
            [tabs addObject:saved];
        }
        NSUInteger selected = selected_tab(group);
        [windows addObject:@{
            @"frame":    NSStringFromRect(group[selected].window.frame),
            @"selected": @(selected),
            @"tabs":     tabs,
        }];
    }
    NSDictionary *file = @{@"version": @(session_version), @"windows": windows};
    return [NSJSONSerialization dataWithJSONObject:file options:NSJSONWritingSortedKeys error:NULL];
}

/*
 * restorable_frame — a saved window frame, if it is still worth using: big
 * enough, and on a screen that is connected now.
 *
 * Inputs:
 *   text  — the frame as NSStringFromRect wrote it, or nil
 *   frame — out: the frame
 *
 * Output:
 *   YES to use it, NO to leave the window where it opened.
 */
static BOOL
restorable_frame(NSString *text, NSRect *frame)
{
    if (![text isKindOfClass:NSString.class]) {
        return NO;
    }
    *frame = NSRectFromString(text);
    if (frame->size.width < browser_look_window_min_w || frame->size.height < browser_look_window_min_h) {
        return NO;
    }
    for (NSScreen *screen in NSScreen.screens) {
        if (NSIntersectsRect(screen.visibleFrame, *frame)) {
            return YES;
        }
    }
    return NO;
}

/*
 * restore_group — one saved window: its first tab a window of its own, the
 * rest added after it in order, the selected one shown and loaded.
 *
 * Inputs:
 *   context — the app's store, blocker and plugins
 *   saved   — the window's dictionary from the file
 *
 * Output:
 *   the selected tab, or nil when the window had no usable tabs.
 */
static browser_window *
restore_group(browser_context *context, NSDictionary *saved)
{
    NSMutableArray<NSDictionary *> *entries = [NSMutableArray array];
    NSArray *tabs = [saved isKindOfClass:NSDictionary.class] ? saved[@"tabs"] : nil;
    for (NSDictionary *tab in [tabs isKindOfClass:NSArray.class] ? tabs : @[]) {
        if (![tab isKindOfClass:NSDictionary.class]) {
            continue;
        }
        NSString *url   = [tab[@"url"] isKindOfClass:NSString.class] ? tab[@"url"] : @"";
        NSString *title = [tab[@"title"] isKindOfClass:NSString.class] ? tab[@"title"] : @"";
        NSData   *state = [tab[@"state"] isKindOfClass:NSString.class]
                          ? [[NSData alloc] initWithBase64EncodedString:tab[@"state"] options:0] : nil;
        NSMutableDictionary *entry = [@{@"url": url, @"title": title} mutableCopy];
        if (state.length > 0) {
            entry[@"state"] = state;
        }
        [entries addObject:entry];
    }
    if (entries.count == 0) {
        return nil;
    }
    NSInteger selected = [saved[@"selected"] isKindOfClass:NSNumber.class] ? [saved[@"selected"] integerValue] : 0;
    if (selected < 0 || (NSUInteger)selected >= entries.count) {
        selected = 0;
    }

    browser_window *first = [browser_window open_window_with_context:context private:NO];
    NSRect frame;
    if (restorable_frame(saved[@"frame"], &frame)) {
        [first.window setFrame:frame display:YES];
    }
    NSMutableArray<browser_window *> *opened = [NSMutableArray arrayWithObject:first];
    for (NSUInteger i = 1; i < entries.count; i++) {
        [opened addObject:[opened.lastObject add_tab:NO]];
    }
    for (NSUInteger i = 0; i < entries.count; i++) {
        [opened[i] restore_session_entry:entries[i] now:i == (NSUInteger)selected];
    }
    [opened[selected].window makeKeyAndOrderFront:nil];
    return opened[selected];
}

@implementation browser_session

/*
 * init_with_path: — see session.h.
 */
- (instancetype)
init_with_path:(NSString *)path
{
    if ((self = [super init]) == nil) {
        return nil;
    }
    _path  = [path copy];
    _queue = dispatch_queue_create("browser.session", DISPATCH_QUEUE_SERIAL);
    return self;
}

/*
 * restore_with_context: — see session.h.  The file is read on the main
 * thread: once, at launch, and small.
 */
- (browser_window *)
restore_with_context:(browser_context *)context
{
    NSData *data = [NSData dataWithContentsOfFile:self.path];
    NSDictionary *file = data != nil ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    if (![file isKindOfClass:NSDictionary.class]
        || ![file[@"version"] isEqual:@(session_version)]
        || ![file[@"windows"] isKindOfClass:NSArray.class]) {
        return nil;
    }
    browser_window *front = nil;
    for (NSDictionary *saved in [file[@"windows"] reverseObjectEnumerator]) {
        front = restore_group(context, saved) ?: front;
    }
    if (front != nil) {
        [front.window makeKeyAndOrderFront:nil];
        NSLog(@"[session] restored %lu tab(s)", (unsigned long)[browser_window all_windows].count);
    }
    return front;
}

/*
 * write: — hand bytes to the writing queue, unless they are what was last
 * written.
 *
 * Inputs:
 *   bytes — the file's contents
 *   wait  — YES to return only once they are on disk
 */
- (void)
write:(NSData *)bytes wait:(BOOL)wait
{
    if (bytes == nil || [bytes isEqualToData:self.written]) {
        return;
    }
    self.written = bytes;
    NSString *path = self.path;
    void (^block)(void) = ^{
        if (browser_write_file(path.fileSystemRepresentation, bytes.bytes, bytes.length) != 0) {
            NSLog(@"[session] cannot write %@: %s", path, strerror(errno));
        }
    };
    if (wait) {
        dispatch_sync(self.queue, block);
    } else {
        dispatch_async(self.queue, block);
    }
}

/*
 * save_if_changed — see session.h.
 */
- (void)
save_if_changed
{
    if (self.finished) {
        return;
    }
    NSArray<NSArray<browser_window *> *> *groups = session_groups();
    NSString      *mark = session_mark(groups);
    CFAbsoluteTime now  = CFAbsoluteTimeGetCurrent();
    if ([mark isEqualToString:self.mark] && now - self.built_at < browser_look_session_scroll_s) {
        return;
    }
    self.mark     = mark;
    self.built_at = now;
    [self write:session_bytes(groups) wait:NO];
}

/*
 * finish — see session.h.
 */
- (void)
finish
{
    if (!self.finished) {
        [self write:session_bytes(session_groups()) wait:YES];
        self.finished = YES;
    }
}

@end
