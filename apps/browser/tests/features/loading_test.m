/*
 * loading_test — an address whose https:// Browser guessed is loaded
 * over http:// when only that answers, and one that was given as https://
 * is not; the current site is the shown page's, not a stopped load's; a
 * page whose process keeps dying is given up; a private tab's zoom is not
 * remembered for the site.
 */

#import "browser_window.h"
#import "commands.h"

#include "check.h"
#include "test_server.h"

/* What the address bar calls once it has guessed https://. */
@interface browser_window (loading_test) <WKNavigationDelegate>
- (void)load_url:(NSURL *)url guessed:(BOOL)guessed;
- (void)set_zoom:(double)percent;
@end

/*
 * wait_loaded — wait for a tab's load to end, whichever way.
 *
 * Inputs:
 *   tab — the tab
 */
static void
wait_loaded(browser_window *tab)
{
    __block BOOL done = NO;
    [tab when_loaded:^(BOOL ok) { (void)ok; done = YES; }];
    check(check_wait(^bool { return done; }, 15), "load: it ends");
}

/*
 * remembered_zoom — the zoom kept for the test server's host.
 *
 * Inputs:
 *   store — the store
 *
 * Output:
 *   the percentage, 100 when none is kept.
 */
static int
remembered_zoom(browser_store *store)
{
    int zoom = 0;
    browser_store_site_zoom(store, "127.0.0.1", &zoom, NULL);
    return zoom;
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
        [@"<!DOCTYPE html><title>Plain</title>plain" writeToFile:[dir stringByAppendingPathComponent:@"plain.html"]
                                                      atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        NSInteger port = 0;
        NSTask *server = start_test_server(dir, &port);
        NSURL *secure = [NSURL URLWithString:[NSString stringWithFormat:@"https://127.0.0.1:%ld/plain.html", (long)port]];

        browser_window *tab = [browser_window open_window_with_context:context private:NO];
        [tab load_url:secure guessed:YES];
        wait_loaded(tab);
        check([tab.web_view.title isEqualToString:@"Plain"] && [tab.web_view.URL.scheme isEqualToString:@"http"],
              "guessed: the page comes over http when https does not answer");
        [tab load_url:secure];
        wait_loaded(tab);
        check([tab.web_view.title isEqualToString:@"Cannot open the page"], "given: an https address is never loaded over http");

        /* The page shown keeps its host until the next one arrives. */
        [tab load_url:secure guessed:YES];
        wait_loaded(tab);
        NSURL *other = [NSURL URLWithString:[NSString stringWithFormat:@"http://localhost:%ld/plain.html", (long)port]];
        [tab load_url:other];
        [tab.web_view stopLoading];
        check_spin(0.5);
        /* Asked of the page itself: web_view.URL is the stopped load's. */
        __block NSString *shown = nil;
        [tab.web_view evaluateJavaScript:@"location.hostname" completionHandler:^(id value, NSError *error) { (void)error; shown = value; }];
        check(check_wait(^bool { return shown != nil; }, 5) && [shown isEqualToString:@"127.0.0.1"]
              && [[tab valueForKey:@"current_host"] isEqualToString:shown], "host: a load that is stopped does not change it");
        [tab load_url:other];
        wait_loaded(tab);
        check([[tab valueForKey:@"current_host"] isEqualToString:@"localhost"], "host: the page that arrives does");

        /* A page whose process keeps dying is given up, not reloaded for ever. */
        [tab webViewWebContentProcessDidTerminate:tab.web_view];
        wait_loaded(tab);
        check([tab.web_view.title isEqualToString:@"Plain"], "crash: the first reloads the page");
        [tab webViewWebContentProcessDidTerminate:tab.web_view];
        wait_loaded(tab);
        check([tab.web_view.title isEqualToString:@"Cannot open the page"], "crash: the second soon after shows the error page");

        browser_window *private_tab = [browser_window open_window_with_context:context private:YES];
        [private_tab load_url:secure guessed:YES];
        wait_loaded(private_tab);
        [private_tab set_zoom:150];
        check(private_tab.web_view.pageZoom == 1.5 && remembered_zoom(store) == 100, "zoom: a private tab's is not remembered");
        [tab load_url:secure guessed:YES];
        wait_loaded(tab);
        [tab set_zoom:125];
        check(remembered_zoom(store) == 125, "zoom: an ordinary tab's is");

        [server terminate];
        for (browser_window *open in [browser_window all_windows]) {
            [open.window close];
        }
        check_spin(0.2);
        browser_store_close(store);
    }
    return check_result();
}
