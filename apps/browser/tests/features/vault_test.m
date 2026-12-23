/*
 * vault_test — filling from Vault, through a real browser window and a
 * stand-in for Vault: a thread answering vault_protocol.h on a
 * scratch socket.  Which fields get a fill button, that Vault is asked
 * nothing until one is clicked, that a click fills that field alone, from
 * a menu when there are several entries, and that a script's click does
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
static BOOL                            single;   /* the stand-in has one entry, not two */
static NSMenu                         *popped;   /* the menu last popped up */

/*
 * always_yes — stands for -[NSWindow isKeyWindow]: a test program is never
 * the active app, and WebKit takes clicks only in the window in use.
 */
static BOOL
always_yes(id self, SEL cmd)
{
    return YES;
}

/*
 * keep_menu — stands for -[NSMenu popUpMenuPositioningItem:atLocation:inView:],
 * which would wait for the user: keeps the menu in popped.
 */
static BOOL
keep_menu(NSMenu *self, SEL cmd, NSMenuItem *item, NSPoint at, NSView *view)
{
    popped = self;
    return YES;
}

/*
 * serve — the stand-in for Vault: answer every client of a listening socket,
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
            NSDictionary *work = @{ @"id": @"A", @"title": @"Work", @"username": @"ann", @"password": @YES, @"otp": @YES };
            NSDictionary *home = @{ @"id": @"B", @"title": @"Home", @"username": @"bob", @"password": @YES, @"otp": @NO };
            answer = @{ @"ok": @YES, @"locked": @(locked), @"entries": locked ? @[] : (single ? @[work] : @[work, home]) };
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
    check_wait(^bool { return done; }, 5);
    return result;
}

/* Where the fill button beside a field is, in the page: "x y" of its
 * middle, or "" when it has none.  doc is the field's document.            */
static NSString *const button_script =
    @"(function (doc, id) { var f = doc.getElementById(id).getBoundingClientRect(), out = '';"
    @" doc.querySelectorAll('div').forEach(function (d) { var r = d.getBoundingClientRect();"
    @"  if (d.style.zIndex === '2147483647' && d.style.visibility === 'visible' && Math.abs(r.top + r.height / 2 - f.top - f.height / 2) < 1"
    @"      && r.left > f.right - 30 && r.left < f.right + 10) { out = (r.left + r.width / 2) + ' ' + (r.top + r.height / 2); } });"
    @" return out; })(%@, '%@')";

/*
 * button_at — where a field's fill button is, waiting for it to appear.
 *
 * Inputs:
 *   doc — JavaScript for the field's document
 *
 * Output:
 *   "x y" in that document's viewport, or "" when there is none.
 */
static NSString *
button_at(browser_window *tab, NSString *doc, NSString *field)
{
    __block NSString *at = @"";
    check_wait(^bool {
        at = run_js(tab.web_view, [NSString stringWithFormat:button_script, doc, field]);
        return at.length > 0;
    }, 0.7);
    return at;
}

/*
 * open_page — put a page in the tab and wait for it.
 *
 * Inputs:
 *   tab  — the tab
 *   body — the page's body
 *   base — its address
 */
static void
open_page(browser_window *tab, NSString *body, NSString *base)
{
    [tab.web_view loadHTMLString:[NSString stringWithFormat:@"<!DOCTYPE html><title>t</title>%@"
                                  @"<script>var sent=0;addEventListener('submit',e=>{sent++;e.preventDefault()})</script>", body]
                         baseURL:[NSURL URLWithString:base]];
    check_spin(0.1);
    check_wait(^bool { return !tab.web_view.loading; }, 10);
}

/*
 * has_button — does a field of a page get a fill button?
 */
static BOOL
has_button(browser_window *tab, NSString *body, NSString *base, NSString *field)
{
    open_page(tab, body, base);
    return button_at(tab, @"document", field).length > 0;
}

/*
 * click_at — a real click in the web view, handed to it directly: a
 * test's window does not pass mouse events on.
 *
 * Inputs:
 *   at — "x y" in the page's viewport
 *   dx, dy — added to it: where a frame's viewport starts
 */
static void
click_at(browser_window *tab, NSString *at, double dx, double dy)
{
    NSArray<NSString *> *xy    = [at componentsSeparatedByString:@" "];
    NSPoint              point = NSMakePoint(xy.firstObject.doubleValue + dx, xy.lastObject.doubleValue + dy);
    NSPoint              where = [tab.web_view convertPoint:point toView:nil];
    NSEvent *(^event)(NSEventType, float) = ^(NSEventType type, float pressure) {
        return [NSEvent mouseEventWithType:type location:where modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime
                              windowNumber:tab.window.windowNumber context:nil eventNumber:0 clickCount:1 pressure:pressure];
    };
    [tab.window makeFirstResponder:tab.web_view];
    [tab.web_view mouseDown:event(NSEventTypeLeftMouseDown, 1)];
    [tab.web_view mouseUp:event(NSEventTypeLeftMouseUp, 0)];
}

/*
 * menu_after — click a field's fill button and wait for a menu.
 *
 * Output:
 *   the titles of its items joined by ", ", or "" when none came.
 */
static NSString *
menu_after(browser_window *tab, NSString *field)
{
    popped = nil;
    click_at(tab, button_at(tab, @"document", field), 0, 0);
    check_wait(^bool { return popped != nil; }, 2);
    return [[popped.itemArray valueForKey:@"title"] componentsJoinedByString:@", "] ?: @"";
}

/*
 * choose — choose an item of the menu last popped up.
 */
static void
choose(NSInteger index)
{
    NSMenuItem *item = popped.itemArray[(NSUInteger)index];
    [NSApp sendAction:item.action to:item.target from:item];
}

/*
 * wait_js — wait for a JavaScript expression to have a value.
 *
 * Output:
 *   whether it came to it.
 */
static BOOL
wait_js(browser_window *tab, NSString *script, NSString *value)
{
    return check_wait(^bool { return [run_js(tab.web_view, script) isEqualToString:value]; }, 3);
}

int
main(void)
{
    @autoreleasepool {
        char scratch[1024];
        check_scratch_dir(scratch, sizeof scratch);
        [NSApplication sharedApplication];
        class_replaceMethod(NSWindow.class, @selector(isKeyWindow), (IMP)always_yes, "B@:");
        class_replaceMethod(NSMenu.class, @selector(popUpMenuPositioningItem:atLocation:inView:), (IMP)keep_menu, "B@:@{CGPoint=dd}@");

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

        NSString *secret = @"p\"'\\ä</script>";

        /* Off, as it starts. */
        check(!context.vault.enabled, "setting: off until turned on");
        check(!has_button(tab, login, site, @"u"), "off: a sign-in form has no buttons");

        /* Turned on with the page open. */
        context.vault.enabled = YES;
        check(button_at(tab, @"document", @"u").length > 0, "on: the open page gets its buttons at once");

        /* Which fields. */
        check(has_button(tab, login, site, @"u") && button_at(tab, @"document", @"p").length > 0, "fields: the user name and password of a sign-in form");
        check(has_button(tab, @"<input id=u name=q1><input id=p type=password>", site, @"u"), "fields: unmarked ones outside a form, by their place");
        check(has_button(tab, @"<form><input id=u name=username></form>", site, @"u"), "fields: a user name alone");
        check(has_button(tab, @"<form><input id=c name='credentials.totp'></form>", site, @"c"), "fields: a one-time code");
        check(!has_button(tab, @"<form><input id=s name=search2></form>", site, @"s"), "fields: not any text field");
        check(!has_button(tab, @"<form><input id=e type=email><input id=n type=password><input type=password></form>", site, @"e"),
              "fields: not a sign-up form, two passwords");
        check(!has_button(tab, @"<form><input id=e type=email><input id=n type=password autocomplete=new-password></form>", site, @"n"),
              "fields: not a new password");
        check(!has_button(tab, login, @"http://login.example.com/", @"u"), "pages: none over HTTP");
        check(!has_button(tab, @"<div style='opacity:0'><input id=p type=password></div>", site, @"p"), "fields: not one the page has faded out");

        /* The buttons follow the page. */
        open_page(tab, @"<div id=d></div>", site);
        run_js(tab.web_view, @"d.innerHTML='<input id=u name=username><p><input id=p type=password>';1");
        check(button_at(tab, @"document", @"p").length > 0, "page: a form added later gets its buttons");
        run_js(tab.web_view, @"d.style.paddingTop='90px';1");
        check_spin(0.4);
        check(button_at(tab, @"document", @"p").length > 0, "page: a button moves with its field");
        run_js(tab.web_view, @"d.innerHTML='';1");
        check_spin(0.4);
        check([run_js(tab.web_view, @"document.querySelectorAll('html > div').length") isEqualToString:@"0"], "page: and goes with it");
        open_page(tab, @"<dialog id=d style='transform:translate(9px,9px)'><input id=p type=password></dialog><script>d.showModal()</script>", site);
        single = YES;
        click_at(tab, button_at(tab, @"document", @"p"), 0, 0);
        check(wait_js(tab, @"p.value", secret), "page: a button works in a modal dialog");

        /* Vault is asked on a click, and only on a real one. */
        NSUInteger before = asked_count();
        open_page(tab, login, site);
        run_js(tab.web_view, @"u.focus();1");
        button_at(tab, @"document", @"u");
        run_js(tab.web_view, @"document.querySelectorAll('html > div').forEach(d=>{d.click();d.dispatchEvent(new MouseEvent('click',{bubbles:true}))});1");
        check_spin(0.4);
        check(asked_count() == before, "ask: focus and a script's click ask Vault nothing");

        /* One entry fills at once, one field a click. */
        popped = nil;
        click_at(tab, button_at(tab, @"document", @"u"), 0, 0);
        check(wait_js(tab, @"u.value", @"ann"), "one entry: a click fills the user name");
        check([run_js(tab.web_view, @"p.value") isEqualToString:@""], "one entry: and leaves the password alone");
        check([run_js(tab.web_view, @"document.activeElement.id") isEqualToString:@"u"], "one entry: the field keeps the focus");
        click_at(tab, button_at(tab, @"document", @"p"), 0, 0);
        check(wait_js(tab, @"p.value", secret), "one entry: the password's button fills it, every character kept");
        check(popped == nil, "one entry: no menu");
        check([run_js(tab.web_view, @"sent") isEqualToString:@"0"], "one entry: nothing submitted");

        /* Several are offered in a menu. */
        single = NO;
        open_page(tab, login, @"https://login.example.com:8443/");
        check([menu_after(tab, @"p") isEqualToString:both], "several: a menu of them");
        NSDictionary *last = asked.lastObject;
        check([last[@"host"] isEqual:@"login.example.com"] && [last[@"port"] isEqual:@8443], "several: the site asked about is the page's, port and all");
        choose(1);
        check(wait_js(tab, @"p.value", secret) && [run_js(tab.web_view, @"u.value") isEqualToString:@""], "several: the choice fills that field alone");
        check([asked.lastObject[@"id"] isEqual:@"B"] && [asked.lastObject[@"want"] isEqual:@"login"], "several: only the chosen entry was asked for");

        /* The command fills the whole form. */
        open_page(tab, login, site);
        popped = nil;
        [(browser_vault_tab *)[tab valueForKey:@"vault"] fill];
        check(check_wait(^bool { return popped != nil; }, 2), "command: a menu");
        choose(0);
        check(wait_js(tab, @"u.value", @"ann") && wait_js(tab, @"p.value", secret), "command: the user name and password together");

        /* One-time codes: one of the two entries has one. */
        open_page(tab, @"<form><input id=c autocomplete=one-time-code></form>", site);
        click_at(tab, button_at(tab, @"document", @"c"), 0, 0);
        check(wait_js(tab, @"c.value", @"123456"), "code: filled from the one entry that has one");
        NSMutableString *boxes = [NSMutableString stringWithString:@"<form>"];
        for (int i = 0; i < 6; i++) {
            [boxes appendFormat:@"<input id=b%d maxlength=1 style='width:30px' aria-label='verification code'>", i];
        }
        open_page(tab, [boxes stringByAppendingString:@"</form>"], site);
        click_at(tab, button_at(tab, @"document", @"b5"), 0, 0);
        check(wait_js(tab, @"[b0,b1,b2,b3,b4,b5].map(b=>b.value).join('-')", @"1-2-3-4-5-6"), "code: split over boxes");
        check([run_js(tab.web_view, @"document.querySelectorAll('html > div').length") isEqualToString:@"1"], "code: one button for all the boxes");

        /* Frames: which are one site with the page, and a form in one. */
        check(browser_vault_same_site(@"client.schwab.com", @"sws-gateway-nr.schwab.com"), "frames: a sibling host is the same site");
        check(browser_vault_same_site(@"schwab.com", @"login.schwab.com"), "frames: a host under the page's is the same site");
        check(!browser_vault_same_site(@"schwab.com", @"evilschwab.com"), "frames: a lookalike is not");
        check(!browser_vault_same_site(@"a.github.io", @"b.github.io") && !browser_vault_same_site(@"a.com", @"b.com"),
              "frames: nor two hosts under a shared suffix");
        check(!browser_vault_same_site(@"10.0.0.1", @"0.0.1") && browser_vault_same_site(@"10.0.0.1", @"10.0.0.1"),
              "frames: an IP address is only itself");
        single = YES;
        open_page(tab, [NSString stringWithFormat:@"<iframe id=f style='border:0;position:absolute;left:40px;top:50px;width:500px' srcdoc=\"%@\"></iframe>", login], site);
        check_wait(^bool { return [run_js(tab.web_view, @"!!(f.contentDocument && f.contentDocument.getElementById('p'))") isEqualToString:@"1"]; }, 5);
        click_at(tab, button_at(tab, @"f.contentDocument", @"p"), 40, 50);
        check(wait_js(tab, @"f.contentDocument.getElementById('p').value", secret), "frames: a button in the page's own frame fills it");
        check([asked.lastObject[@"host"] isEqual:@"login.example.com"], "frames: the site asked about is the page's");

        /* The page goes elsewhere between the menu and the choice. */
        single = NO;
        open_page(tab, login, site);
        menu_after(tab, @"p");
        open_page(tab, login, @"https://evil.example.net/");
        choose(0);
        check_spin(0.7);
        check([run_js(tab.web_view, @"u.value+p.value") isEqualToString:@""], "elsewhere: never into another site's page");

        /* Locked, and off again. */
        locked = YES;
        open_page(tab, login, site);
        check([menu_after(tab, @"u") isEqualToString:@"Vault is locked"], "locked: the menu says so");
        locked = NO;
        context.vault.enabled = NO;
        check_spin(0.4);
        check(button_at(tab, @"document", @"u").length == 0, "off again: the open page loses its buttons");
        [tab.window close];
        unlink(address.sun_path);
        rmdir(path);
    }
    return check_result();
}
