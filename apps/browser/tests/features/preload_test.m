/*
 * preload_test — Settings ▸ Loading's link prefetching: WebKit fetches what
 * a page's <link rel=prefetch> names while the switch is on, and not while
 * it is off or in a private window.  The local server's log tells.
 */

#import "browser_window.h"
#import "commands.h"

#include "check.h"
#include "test_server.h"

/*
 * prefetched — load a page naming a file to prefetch in a new tab, and see
 * whether the server is asked for that file.
 *
 * Inputs:
 *   context    — the settings
 *   is_private — in a private window
 *   dir        — the folder served
 *   port       — the server's port
 *   log        — what the server has written so far, appended to as it does
 *   name       — the page's name, new for each call
 *
 * Output:
 *   whether the file was asked for within two seconds of the load.
 */
static bool
prefetched(browser_context *context, BOOL is_private, NSString *dir, NSInteger port, NSMutableString *log, NSString *name)
{
    NSString *next = [NSString stringWithFormat:@"/%@-next.html", name];
    NSString *page = [NSString stringWithFormat:@"<!DOCTYPE html><title>%@</title><link rel=prefetch href=\"%@\">", name, next];
    [page writeToFile:[dir stringByAppendingFormat:@"/%@.html", name] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    [@"<!DOCTYPE html>next" writeToFile:[dir stringByAppendingString:next] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    browser_window *tab = [browser_window open_window_with_context:context private:is_private];
    [tab load_url:[NSURL URLWithString:[NSString stringWithFormat:@"http://127.0.0.1:%ld/%@.html", (long)port, name]]];
    __block BOOL loaded = NO;
    [tab when_loaded:^(BOOL ok) { loaded = ok; }];
    check(check_wait(^bool { return loaded; }, 15), "prefetch: the page loads");
    return check_wait(^bool {
        @synchronized (log) {
            return [log containsString:next];
        }
    }, 2);
}

int
main(void)
{
    @autoreleasepool {
        [NSApplication sharedApplication];
        char scratch[1024];
        check_scratch_dir(scratch, sizeof scratch);
        NSString *dir = @(scratch);
        browser_store *store = browser_store_open(1, NULL);
        if (store == NULL) {
            fprintf(stderr, "cannot open the store\n");
            return 2;
        }
        browser_commands_install();
        browser_context *context = [[browser_context alloc] init_with_store:store];
        NSInteger port = 0;
        NSTask *server = start_test_server(dir, &port);
        NSMutableString *log = [NSMutableString string];
        NSFileHandle *output = ((NSPipe *)server.standardOutput).fileHandleForReading;
        output.readabilityHandler = ^(NSFileHandle *handle) {
            NSString *text = [[NSString alloc] initWithData:handle.availableData encoding:NSUTF8StringEncoding];
            @synchronized (log) {
                [log appendString:text ?: @""];
            }
        };

        check(!prefetched(context, NO, dir, port, log, @"off"), "prefetch: nothing is fetched ahead by default");
        context.link_prefetch = YES;
        check(prefetched(context, NO, dir, port, log, @"on"), "prefetch: what the page names is, once the switch is on");
        check(!prefetched(context, YES, dir, port, log, @"private"), "prefetch: but never in a private window");

        output.readabilityHandler = nil;
        [server terminate];
        for (browser_window *open in [browser_window all_windows]) {
            [open.window close];
        }
        check_spin(0.2);
        browser_store_close(store);
    }
    return check_result();
}
