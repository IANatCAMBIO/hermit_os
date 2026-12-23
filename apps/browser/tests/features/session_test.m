/*
 * session_test — the open tabs come back at the next launch: two windows
 * of tabs on local pages are written to the session file (private tabs
 * left out), only when they changed; a restore (after a crash, with no
 * finish) gives the windows back in their order, the tabs in theirs, the
 * selected tab loaded with its Back list and the others waiting with their
 * titles until selected; a quit (finish) writes the tabs before the
 * windows close and is restored too.
 */

#import "browser_window.h"
#import "commands.h"
#import "session.h"
#import "ui_util.h"

#include "check.h"

/*
 * page — write a small page and give its file URL.
 *
 * Inputs:
 *   dir  — the scratch directory
 *   name — the page's file name and title
 *
 * Output:
 *   the URL.
 */
static NSURL *
page(NSString *dir, NSString *name)
{
    NSString *path = [dir stringByAppendingPathComponent:[name stringByAppendingPathExtension:@"html"]];
    [[NSString stringWithFormat:@"<!DOCTYPE html><html><head><title>%@</title></head><body>%@</body></html>", name, name]
        writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    return [NSURL fileURLWithPath:path];
}

/*
 * load_and_wait — load a URL in a tab and wait for it to finish.
 *
 * Inputs:
 *   tab — the tab
 *   url — the URL
 */
static void
load_and_wait(browser_window *tab, NSURL *url)
{
    [tab load_url:url];
    __block BOOL done = NO;
    [tab when_loaded:^(BOOL ok) { done = YES; }];
    check_wait(^bool { return done; }, 10);
}

/*
 * close_all — close every tab and let them go.
 */
static void
close_all(void)
{
    for (browser_window *tab in [browser_window all_windows]) {
        [tab.window close];
    }
    check_spin(0.2);
}

/*
 * session_file — the session file, parsed.
 *
 * Inputs:
 *   path — the file
 *
 * Output:
 *   the dictionary, or nil.
 */
static NSDictionary *
session_file(NSString *path)
{
    NSData *data = [NSData dataWithContentsOfFile:path];
    return data != nil ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
}

int
main(void)
{
    @autoreleasepool {
        [NSApplication sharedApplication];
        char scratch[1024];
        check_scratch_dir(scratch, sizeof scratch);
        NSString *dir = @(scratch);
        char *err = NULL;
        browser_store *store = browser_store_open(1, &err);
        if (store == NULL) {
            fprintf(stderr, "cannot open the store: %s\n", err);
            return 2;
        }
        browser_commands_install();
        browser_context *context = [[browser_context alloc] init_with_store:store];
        NSURL *a = page(dir, @"Alpha"), *b = page(dir, @"Bravo"), *c = page(dir, @"Charlie"), *d = page(dir, @"Delta");
        NSString *path = [dir stringByAppendingPathComponent:@"session.json"];

        /* Window one: Alpha then Bravo in its first tab (so it has a Back
         * list), Charlie in a second.  Window two, in front: Delta.  A
         * private window is open too. */
        browser_window *one = [browser_window open_window_with_context:context private:NO];
        load_and_wait(one, a);
        load_and_wait(one, b);
        browser_window *one_second = [one add_tab:NO];
        load_and_wait(one_second, c);
        browser_window *private_tab = [browser_window open_window_with_context:context private:YES];
        load_and_wait(private_tab, a);
        browser_window *two = [browser_window open_window_with_context:context private:NO];
        load_and_wait(two, d);
        [two.window makeKeyAndOrderFront:nil];
        check_spin(0.2);

        browser_session *session = [[browser_session alloc] init_with_path:path];
        [session save_if_changed];
        check_spin(0.3);
        NSDictionary *file = session_file(path);
        NSArray *windows = file[@"windows"];
        check(file != nil && [file[@"version"] integerValue] == 1, "save: a session file");
        check(windows.count == 2, "save: the two ordinary windows, the private one left out");
        check(windows.count == 2 && [windows[0][@"tabs"][0][@"url"] isEqualToString:d.absoluteString], "save: the front window first");
        check(windows.count == 2 && [windows[1][@"tabs"] count] == 2
              && [windows[1][@"tabs"][0][@"url"] isEqualToString:b.absoluteString]
              && [windows[1][@"tabs"][1][@"url"] isEqualToString:c.absoluteString]
              && [windows[1][@"tabs"][0][@"title"] isEqualToString:@"Bravo"], "save: tabs in order, with address and title");
        check(windows.count == 2 && [windows[1][@"tabs"][0][@"state"] length] > 0, "save: WebKit's back-forward state");

        NSDate *written = [NSFileManager.defaultManager attributesOfItemAtPath:path error:NULL].fileModificationDate;
        check_spin(1.1);
        [session save_if_changed];
        check_spin(0.3);
        check([[NSFileManager.defaultManager attributesOfItemAtPath:path error:NULL].fileModificationDate isEqualToDate:written],
              "save: nothing changed, nothing written");

        /* A crash: the windows go without finish. */
        close_all();
        browser_session *after_crash = [[browser_session alloc] init_with_path:path];
        browser_window *front = [after_crash restore_with_context:context];
        check(front != nil && [front.current_url isEqualToString:d.absoluteString], "restore: the front window's tab");
        NSArray<browser_window *> *tabs = [browser_window all_windows];
        check(tabs.count == 3, "restore: every ordinary tab, no private one");
        browser_window *back = nil, *waiting = nil;
        for (browser_window *tab in tabs) {
            if ([tab.current_url isEqualToString:b.absoluteString]) {
                back = tab;
            } else if ([tab.current_url isEqualToString:c.absoluteString]) {
                waiting = tab;
            }
        }
        check(back != nil && waiting != nil && back.window.tabGroup == waiting.window.tabGroup
              && [back.window.tabGroup.windows indexOfObject:back.window] < [back.window.tabGroup.windows indexOfObject:waiting.window],
              "restore: a window's tabs together, in order");
        check(NSApp.keyWindow == nil || NSApp.keyWindow == front.window, "restore: the front window is key");
        check(check_wait(^bool { return back.web_view.URL != nil && !back.web_view.loading && back.web_view.canGoBack; }, 10)
              && [back.web_view.backForwardList.backItem.URL isEqual:a], "restore: the selected tab loads, Back list and all");
        check(waiting.web_view.URL == nil && [waiting.window.title hasPrefix:@"Charlie"], "restore: a background tab waits, its title shown");
        [waiting.window makeKeyAndOrderFront:nil];
        /* The window cannot be key in a test process, nor count as visible
         * behind other apps' windows, so it is told as AppKit would tell it. */
        [NSNotificationCenter.defaultCenter postNotificationName:NSWindowDidBecomeKeyNotification object:waiting.window];
        check(check_wait(^bool { return [waiting.web_view.URL isEqual:c]; }, 10), "restore: selecting it loads it");

        /* A quit: finish writes the tabs, the windows closing after it
         * leave the file alone, and the next launch restores them. */
        [after_crash finish];
        check([session_file(path)[@"windows"] count] == 2, "finish: the tabs written");
        close_all();
        [after_crash save_if_changed];
        check([session_file(path)[@"windows"] count] == 2, "finish: no more writes, the closing windows leave it");
        check([[[browser_session alloc] init_with_path:path] restore_with_context:context] != nil
              && [browser_window all_windows].count == 3, "restore: a quit's tabs come back too");
        close_all();

        /* Nothing to restore from a missing or broken file. */
        [NSFileManager.defaultManager removeItemAtPath:path error:NULL];
        check([[[browser_session alloc] init_with_path:path] restore_with_context:context] == nil, "restore: no file, nothing");
        [@"{not json" writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        check([[[browser_session alloc] init_with_path:path] restore_with_context:context] == nil, "restore: a broken file, nothing");

        close_all();
        browser_store_close(store);
    }
    return check_result();
}
