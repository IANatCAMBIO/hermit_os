/*
 * vault_test — filling from Vault, through a real browser window and a
 * stand-in for the plugin: a thread answering vault_protocol.h on a
 * scratch socket.  Which fields are offered, that nothing is asked while
 * the setting is off or the page is not HTTPS, that the panel leaves the
 * keyboard alone, and that choosing an entry fills the form and submits
 * nothing.  Pages are given an https://login.example.com address; nothing
 * is fetched.
 */

#import "browser_window.h"
#import "commands.h"
#import "ui_util.h"
#import "vault.h"

#import <objc/runtime.h>

#include <sys/socket.h>
#include <sys/un.h>

#include "check.h"
#include "vault_protocol.h"

static NSMutableArray<NSDictionary *> *asked;    /* the requests served; guarded by itself */
static BOOL                            locked;   /* what the stand-in says of the database */

/*
 * always_yes — stands for -[NSWindow isKeyWindow]: a test program is never
 * the active app, and the panel is shown only in the window in use.
 */
static BOOL
always_yes(id self, SEL cmd)
{
    return YES;
}

/*
 * serve — the stand-in plugin: answer every client of a listening socket,
 * for the life of the program.
 *
 * Inputs:
 *   fd — the socket
 */
static void
serve(int fd)
{
    for (;;) {
        int            client = accept(fd, NULL, NULL);
        NSMutableData *data   = [NSMutableData data];
        char           buf[4096];
        ssize_t        n;
        while ((n = read(client, buf, sizeof buf)) > 0) {
            [data appendBytes:buf length:(NSUInteger)n];
        }
        NSDictionary *request = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
        NSDictionary *answer;
        if ([request[@"op"] isEqual:@"list"]) {
            answer = @{ @"ok": @YES, @"locked": @(locked), @"entries": locked ? @[] : @[
                @{ @"id": @"A", @"title": @"Work", @"username": @"ann", @"password": @YES, @"otp": @YES },
                @{ @"id": @"B", @"title": @"Home", @"username": @"bob", @"password": @YES, @"otp": @NO }] };
        } else if ([request[@"want"] isEqual:@"otp"]) {
            answer = @{ @"ok": @YES, @"otp": @"123456" };
        } else {
            answer = @{ @"ok": @YES, @"username": @"ann", @"password": @"p\"'\\ä</script>" };
        }
        @synchronized (asked) {
            [asked addObject:request ?: @{}];
        }
        NSData *reply = [NSJSONSerialization dataWithJSONObject:answer options:0 error:NULL];
        write(client, reply.bytes, reply.length);
        close(client);
    }
}

/*
 * asked_count — how many requests the stand-in has served.
 */
static NSUInteger
asked_count(void)
{
    @synchronized (asked) {
        return asked.count;
    }
}

/*
 * run_js — evaluate JavaScript in the page's own world and wait.
 *
 * Output:
 *   its value as text.
 */
static NSString *
run_js(WKWebView *view, NSString *script)
{
    __block NSString *result = nil;
    __block int       done   = 0;
    [view evaluateJavaScript:script completionHandler:^(id value, NSError *error) {
        result = [value description] ?: error.localizedDescription;
        done   = 1;
    }];
    check_wait(^int { return done; }, 5);
    return result;
}

/*
 * panel_of — the suggestions a tab is showing.
 *
 * Output:
 *   the panel, or nil.
 */
static NSPanel *
panel_of(browser_window *tab)
{
    return [tab valueForKeyPath:@"vault.panel"];
}

/*
 * rows_of — a panel's entries.
 *
 * Output:
 *   its buttons, top to bottom.
 */
static NSArray<NSButton *> *
rows_of(NSPanel *panel)
{
    return ((NSStackView *)panel.contentView.subviews.firstObject).arrangedSubviews;
}

/*
 * open_page — put a page in the tab, then focus one of its fields.
 *
 * Inputs:
 *   tab   — the tab
 *   body  — the page's body
 *   base  — its address
 *   field — the id of the field to focus
 */
static void
open_page(browser_window *tab, NSString *body, NSString *base, NSString *field)
{
    [tab.web_view loadHTMLString:[NSString stringWithFormat:@"<!DOCTYPE html><title>t</title>%@"
                                  @"<script>var sent=0;addEventListener('submit',e=>{sent++;e.preventDefault()})</script>", body]
                         baseURL:[NSURL URLWithString:base]];
    check_spin(0.1);
    check_wait(^int { return !tab.web_view.loading; }, 10);
    run_js(tab.web_view, [NSString stringWithFormat:@"document.getElementById('%@').focus();1", field]);
}

/*
 * offered — does focusing a field bring up the panel?
 *
 * Output:
 *   the titles of its rows joined by ", ", or "" when it stays down.
 */
static NSString *
offered(browser_window *tab, NSString *body, NSString *base, NSString *field)
{
    open_page(tab, body, base, field);
    check_wait(^int { return panel_of(tab) != nil; }, 0.7);
    NSPanel *panel = panel_of(tab);
    return panel == nil ? @"" : [[rows_of(panel) valueForKey:@"title"] componentsJoinedByString:@", "];
}

int
main(void)
{
    @autoreleasepool {
        char scratch[1024];
        check_scratch_dir(scratch, sizeof scratch);
        [NSApplication sharedApplication];
        class_replaceMethod(NSWindow.class, @selector(isKeyWindow), (IMP)always_yes, "B@:");

        /* The socket's path must fit sun_path, which a deep checkout's
         * scratch folder may not. */
        char path[] = "/tmp/vault_test.XXXXXX";
        struct sockaddr_un address = { .sun_family = AF_UNIX };
        snprintf(address.sun_path, sizeof address.sun_path, "%s/s", mkdtemp(path));
        setenv(VAULT_SOCKET_ENV, address.sun_path, 1);
        int fd = socket(AF_UNIX, SOCK_STREAM, 0);
        check(bind(fd, (struct sockaddr *)&address, sizeof address) == 0 && listen(fd, 8) == 0, "stand-in: listening");
        asked = [NSMutableArray array];
        [NSThread detachNewThreadWithBlock:^{ serve(fd); }];

        char *err = NULL;
        browser_store *store = browser_store_open(1, &err);
        if (store == NULL) {
            fprintf(stderr, "cannot open the store: %s\n", err);
            return 2;
        }
        browser_commands_install();
        browser_context *context = [[browser_context alloc] init_with_store:store];
        browser_window  *tab     = [[browser_window alloc] init_with_context:context private:NO data_store:nil configuration:nil];
        [tab.window orderFront:nil];

        NSString *site  = @"https://login.example.com/x";
        NSString *login = @"<form><input id=u name=identifier autocomplete=username><input id=p type=password autocomplete=current-password>"
                          @"<input type=checkbox><input type=submit></form>";
        NSString *both  = @"Work — ann, Home — bob";

        /* Off, as it starts. */
        check(!context.vault.enabled, "setting: off until turned on");
        check([offered(tab, login, site, @"u") isEqualToString:@""] && asked_count() == 0, "off: a sign-in form asks Vault nothing");

        /* Turned on with the page open. */
        context.vault.enabled = YES;
        check(check_wait(^int { return panel_of(tab) != nil; }, 2), "on: the open page's focused field is offered at once");

        /* Which fields. */
        check([offered(tab, login, site, @"u") isEqualToString:both], "fields: the user name of a sign-in form");
        check([offered(tab, login, site, @"p") isEqualToString:both], "fields: its password");
        check([offered(tab, @"<input id=u name=q1><input type=password>", site, @"u") isEqualToString:both],
              "fields: unmarked ones outside a form, by their place");
        check([offered(tab, @"<form><input id=u name=username></form>", site, @"u") isEqualToString:both], "fields: a user name alone");
        check([offered(tab, @"<form><input id=c name='credentials.totp'></form>", site, @"c") isEqualToString:@"Work — ann"],
              "fields: a code offers only the entry that has one");
        check([offered(tab, @"<form><input id=s name=search2></form>", site, @"s") isEqualToString:@""], "fields: not any text field");
        check([offered(tab, @"<form><input id=e type=email><input id=n type=password><input type=password></form>", site, @"e") isEqualToString:@""],
              "fields: not a sign-up form, two passwords");
        check([offered(tab, @"<form><input id=e type=email><input id=n type=password autocomplete=new-password></form>", site, @"n") isEqualToString:@""],
              "fields: not a new password");

        /* Which pages. */
        NSUInteger before = asked_count();
        check([offered(tab, login, @"http://login.example.com/", @"u") isEqualToString:@""] && asked_count() == before, "pages: HTTP asks Vault nothing");
        offered(tab, login, @"https://login.example.com:8443/", @"u");
        NSDictionary *last = asked.lastObject;
        check([last[@"host"] isEqual:@"login.example.com"] && [last[@"port"] isEqual:@8443], "pages: the site asked about is the page's, port and all");

        /* Frames: which are one site with the page, and a form in one. */
        check(browser_vault_same_site(@"client.schwab.com", @"sws-gateway-nr.schwab.com"), "frames: a sibling host is the same site");
        check(browser_vault_same_site(@"schwab.com", @"login.schwab.com"), "frames: a host under the page's is the same site");
        check(!browser_vault_same_site(@"schwab.com", @"evilschwab.com"), "frames: a lookalike is not");
        check(!browser_vault_same_site(@"a.github.io", @"b.github.io") && !browser_vault_same_site(@"a.com", @"b.com"),
              "frames: nor two hosts under a shared suffix");
        check(!browser_vault_same_site(@"10.0.0.1", @"0.0.1") && browser_vault_same_site(@"10.0.0.1", @"10.0.0.1"),
              "frames: an IP address is only itself");
        NSString *framed = [NSString stringWithFormat:@"<iframe id=f srcdoc=\"%@\"></iframe>",
                            [login stringByReplacingOccurrencesOfString:@"'" withString:@"&#39;"]];
        [tab.web_view loadHTMLString:[@"<!DOCTYPE html><title>t</title>" stringByAppendingString:framed] baseURL:[NSURL URLWithString:site]];
        check_spin(0.1);
        check_wait(^int { return !tab.web_view.loading && [run_js(tab.web_view, @"!!(f.contentDocument && f.contentDocument.getElementById('u'))") isEqualToString:@"1"]; }, 10);
        check_spin(0.3);
        run_js(tab.web_view, @"f.contentWindow.focus();f.contentDocument.getElementById('u').focus();1");
        check(check_wait(^int { return panel_of(tab) != nil; }, 2), "frames: a sign-in form in the page's own frame is offered");
        check([asked.lastObject[@"host"] isEqual:@"login.example.com"], "frames: the site asked about is the page's");
        [rows_of(panel_of(tab)).firstObject performClick:nil];
        check(check_wait(^int { return [run_js(tab.web_view, @"f.contentDocument.getElementById('p').value") length] > 0; }, 3),
              "frames: the password goes into the frame");
        check([run_js(tab.web_view, @"f.contentDocument.getElementById('u').value") isEqualToString:@"ann"], "frames: and the user name");
        run_js(tab.web_view, @"f.contentDocument.getElementById('u').blur();1");
        check_wait(^int { return panel_of(tab) == nil; }, 2);
        run_js(tab.web_view, @"f.contentDocument.getElementById('u').focus();1");
        check_spin(0.5);
        check(panel_of(tab) == nil, "frames: a filled field is not offered again");

        /* The panel. */
        offered(tab, login, site, @"u");
        NSPanel *panel = panel_of(tab);
        check(panel.parentWindow == tab.window && !panel.canBecomeKeyWindow, "panel: over the window, never takes the keyboard");
        run_js(tab.web_view, @"document.activeElement.blur();1");
        check(check_wait(^int { return panel_of(tab) == nil; }, 2), "panel: gone when the field loses focus");

        /* Filling. */
        offered(tab, login, site, @"u");
        [rows_of(panel_of(tab)).firstObject performClick:nil];
        check(panel_of(tab) == nil, "fill: the panel goes on a choice");
        check_wait(^int { return [run_js(tab.web_view, @"p.value") length] > 0; }, 3);
        check([run_js(tab.web_view, @"u.value") isEqualToString:@"ann"], "fill: the user name in its field");
        check([run_js(tab.web_view, @"p.value") isEqualToString:@"p\"'\\ä</script>"], "fill: the password in its own, every character kept");
        check([run_js(tab.web_view, @"sent") isEqualToString:@"0"], "fill: nothing submitted");
        check([asked.lastObject[@"id"] isEqual:@"A"] && [asked.lastObject[@"want"] isEqual:@"login"], "fill: only the chosen entry was asked for");

        offered(tab, @"<form><input id=c autocomplete=one-time-code></form>", site, @"c");
        [rows_of(panel_of(tab)).firstObject performClick:nil];
        check_wait(^int { return [run_js(tab.web_view, @"c.value") length] > 0; }, 3);
        check([run_js(tab.web_view, @"c.value") isEqualToString:@"123456"], "fill: a one-time code");

        NSMutableString *boxes = [NSMutableString stringWithString:@"<form>"];
        for (int i = 0; i < 6; i++) {
            [boxes appendFormat:@"<input id=b%d maxlength=1 aria-label='verification code'>", i];
        }
        offered(tab, [boxes stringByAppendingString:@"</form>"], site, @"b0");
        [rows_of(panel_of(tab)).firstObject performClick:nil];
        check_wait(^int { return [run_js(tab.web_view, @"b5.value") length] > 0; }, 3);
        check([run_js(tab.web_view, @"[b0,b1,b2,b3,b4,b5].map(b=>b.value).join('-')") isEqualToString:@"1-2-3-4-5-6"],
              "fill: a code split over boxes");

        /* The page goes elsewhere between the choice and the answer. */
        offered(tab, login, site, @"u");
        NSButton *row = rows_of(panel_of(tab)).firstObject;
        open_page(tab, login, @"https://evil.example.net/", @"p");
        [row performClick:nil];
        check_spin(0.7);
        check([run_js(tab.web_view, @"u.value+p.value") isEqualToString:@""], "fill: never into another site's page");

        /* Locked, and off again. */
        locked = YES;
        check([offered(tab, login, site, @"u") isEqualToString:@""], "locked: no panel");
        locked = NO;
        offered(tab, login, site, @"u");
        context.vault.enabled = NO;
        check(panel_of(tab) == nil, "off again: the panel goes");
        before = asked_count();
        run_js(tab.web_view, @"p.focus();1");
        check_spin(0.5);
        check(asked_count() == before, "off again: the open page asks nothing more");
        [tab.window close];
        unlink(address.sun_path);
        rmdir(path);
    }
    return check_result();
}
