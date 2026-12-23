/*
 * redirect_test — a page with something blocked on it that sends the tab
 * to another site by itself is asked about; a page with nothing blocked, a
 * move within the site, a submitted form and Browser's own loads are not.
 * The server answers as 127.0.0.1 and as localhost: two sites.
 */

#import "browser_window.h"
#import "commands.h"

#include "check.h"
#include "test_server.h"

/* How long after its load a page tries to leave: time to mark it as one
 * with an advertisement blocked.                                           */
#define LEAVE_MS 600

/* How often it tries again from then on: more often than a page loads.     */
#define RETRY_MS 5

/* What became of a page (visit).                                           */
typedef enum { page_stayed, page_left, page_asked } outcome;

/*
 * visit — open a page in a tab, mark it as one something was blocked on,
 * and wait for it to leave or for the question.
 *
 * Inputs:
 *   tab     — the tab
 *   port    — the server's port
 *   name    — the page's file
 *   blocked — something was blocked on it
 *
 * Output:
 *   what happened within three seconds.
 */
static outcome
visit(browser_window *tab, NSInteger port, NSString *name, BOOL blocked)
{
    /* A number of its own tells the page from the one before, whose load
     * may still be finishing. */
    static int visits;
    NSString *url = [NSString stringWithFormat:@"http://127.0.0.1:%ld/%@?%d", (long)port, name, ++visits];
    [tab load_url:[NSURL URLWithString:url]];
    BOOL loaded = check_wait(^bool {
        return !tab.web_view.loading && [tab.web_view.URL.absoluteString isEqualToString:url]
               && [tab.web_view.title isEqualToString:@"Ads"];
    }, 5);
    check(loaded, "visit: the page loads");
    if (!loaded) {
        fprintf(stderr, "wanted %s, at %s, title %s\n", url.UTF8String, tab.web_view.URL.absoluteString.UTF8String, tab.web_view.title.UTF8String);
    }
    if (blocked) {
        [tab.page_report add_blocked:[NSURL URLWithString:@"https://ads.example/a.js"]];
    }
    check_wait(^bool { return tab.pending_dialog != nil || [tab.web_view.title isEqualToString:@"Shop"]; }, 3);
    return tab.pending_dialog != nil ? page_asked : [tab.web_view.title isEqualToString:@"Shop"] ? page_left : page_stayed;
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
        NSString *shop = [NSString stringWithFormat:@"http://localhost:%ld/shop.html", (long)port];
        NSDictionary<NSString *, NSString *> *pages = @{
            @"shop.html":  @"<title>Shop</title>",
            @"leave.html": [NSString stringWithFormat:@"<title>Ads</title><script>setTimeout(() => setInterval(() => { location.href = '%@'; }, %d), %d);</script>", shop, RETRY_MS, LEAVE_MS],
            @"within.html": [NSString stringWithFormat:@"<title>Ads</title><script>setTimeout(() => { location.href = '/shop.html'; }, %d);</script>", LEAVE_MS],
            @"form.html":  [NSString stringWithFormat:@"<title>Ads</title><form action='%@'></form><script>setTimeout(() => { document.forms[0].submit(); }, %d);</script>", shop, LEAVE_MS],
            @"still.html": @"<title>Ads</title>",
        };
        for (NSString *name in pages) {
            [[@"<!DOCTYPE html>" stringByAppendingString:pages[name]] writeToFile:[dir stringByAppendingPathComponent:name]
                                                                       atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        }
        browser_window *tab = [browser_window open_window_with_context:context private:NO];

        check(visit(tab, port, @"leave.html", NO) == page_left, "nothing blocked: the page goes where it likes");
        check(visit(tab, port, @"within.html", YES) == page_left, "within the site: not asked about");
        check(visit(tab, port, @"form.html", YES) == page_left, "a submitted form: not asked about");

        check(visit(tab, port, @"leave.html", YES) == page_asked, "a page with ads that leaves by itself: asked about");
        check([tab.pending_dialog[@"kind"] isEqualToString:@"redirect"] && [tab.pending_dialog[@"to"] isEqualToString:@"localhost"]
              && [tab.pending_dialog[@"host"] isEqualToString:@"127.0.0.1"], "the question names both sites");
        [tab answer_dialog:@{ @"accept": @NO }];
        check_spin(LEAVE_MS * 3 / 1000.0);
        check([tab.web_view.title isEqualToString:@"Ads"] && tab.pending_dialog == nil, "stay: the page is kept, and not asked about again");
        [tab load_url:[NSURL URLWithString:shop]];
        check(check_wait(^bool { return [tab.web_view.title isEqualToString:@"Shop"]; }, 5), "stay: the user can still go anywhere, though it keeps trying");
        check(context.redirect_sites.count == 0, "stay: nothing is remembered unasked");

        check(visit(tab, port, @"leave.html", YES) == page_asked, "the next visit is asked about again");
        check_spin(0.5);
        [tab answer_dialog:@{ @"accept": @YES }];
        check(check_wait(^bool { return [tab.web_view.title isEqualToString:@"Shop"]; }, 5), "go: the page leaves, though it kept trying meanwhile");

        visit(tab, port, @"leave.html", YES);
        [tab answer_dialog:@{ @"accept": @NO, @"remember": @YES }];
        check([context.redirect_sites isEqualToDictionary:@{ @"127.0.0.1": @NO }], "remember: the refusal is kept");
        check(visit(tab, port, @"leave.html", YES) == page_stayed, "remember: and the page kept without a question");
        visit(tab, port, @"still.html", NO);        /* the page kept would leave at once */
        context.redirect_sites = @{ @"127.0.0.1": @YES };
        check(visit(tab, port, @"leave.html", YES) == page_left, "remember: a site allowed leaves without a question");
        context.redirect_sites = @{};
        check(context.redirect_sites.count == 0, "remember: and is forgotten");

        context.redirect_guard = NO;
        check(visit(tab, port, @"leave.html", YES) == page_left, "switched off: nothing is asked");
        context.redirect_guard = YES;

        browser_window *private_tab = [browser_window open_window_with_context:context private:YES];
        check(visit(private_tab, port, @"leave.html", YES) == page_asked, "a private window asks too");
        [private_tab answer_dialog:@{ @"accept": @NO, @"remember": @YES }];
        check(context.redirect_sites.count == 0, "but remembers nothing");

        visit(tab, port, @"leave.html", YES);
        [tab.window close];
        check_spin(0.5);
        check(YES, "a tab closed with the question up does not crash");

        [server terminate];
        for (browser_window *open in [browser_window all_windows]) {
            [open.window close];
        }
        check_spin(0.2);
        browser_store_close(store);
    }
    return check_result();
}
