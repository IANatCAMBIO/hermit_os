/*
 * autofill_test — form filling through the app's own objects: the page
 * script recognises fields by autocomplete attribute and by name, posts a
 * request when one takes focus, and fills a form from values; the
 * address and card menus; the Keychain round trip; the Luhn check; the
 * Firefox address import.
 */

#import "autofill.h"
#import "commands.h"

#include "check.h"

/* Receives the page script's requests.                                     */
@interface request_sink : NSObject <WKScriptMessageHandler>
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *requests;
@end

@implementation request_sink

/*
 * userContentController:didReceiveScriptMessage: — keep a request.
 */
- (void)
userContentController:(WKUserContentController *)controller didReceiveScriptMessage:(WKScriptMessage *)message
{
    if ([message.body isKindOfClass:NSDictionary.class]) {
        [self.requests addObject:message.body];
    }
}

@end

/*
 * run_js — evaluate JavaScript in the client world, where the autofill
 * script lives, and wait for its value.
 */
static id
run_js(WKWebView *view, NSString *script)
{
    __block id result = nil;
    __block BOOL done = NO;
    [view evaluateJavaScript:script inFrame:nil inContentWorld:WKContentWorld.defaultClientWorld
           completionHandler:^(id value, NSError *error) {
        result = value ?: error.localizedDescription;
        done = YES;
    }];
    while (!done) {
        check_spin(0.02);
    }
    return result;
}

/*
 * wait_requests — spin until the sink holds n requests, or give up.
 */
static BOOL
wait_requests(request_sink *sink, NSUInteger n)
{
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:5];
    while (sink.requests.count < n && [deadline timeIntervalSinceNow] > 0) {
        check_spin(0.05);
    }
    return sink.requests.count >= n;
}

int
main(void)
{
    @autoreleasepool {
        [NSApplication sharedApplication];
        char scratch[1024];
        check_scratch_dir(scratch, sizeof scratch);
        char *err = NULL;
        browser_store *store = browser_store_open(1, &err);
        if (store == NULL) {
            fprintf(stderr, "cannot open the store: %s\n", err);
            return 2;
        }
        browser_commands_install();
        browser_autofill *autofill = [[browser_autofill alloc] init_with_store:store];
        check(autofill.enabled, "switch: on by default");
        autofill.enabled = NO;
        char *flag = browser_store_setting(store, BROWSER_SETTING_AUTOFILL, "?");
        check(strcmp(flag, "0") == 0, "switch: remembered");
        free(flag);
        autofill.enabled = YES;

        /* Luhn. */
        check([[browser_autofill card_number_valid:@"4242 4242 4242 4242"] isEqualToString:@"4242424242424242"], "luhn: a test Visa passes, spaces dropped");
        check([browser_autofill card_number_valid:@"4242 4242 4242 4241"] == nil, "luhn: a wrong digit fails");
        check([browser_autofill card_number_valid:@"1234"] == nil && [browser_autofill card_number_valid:@"42a2424242424242"] == nil,
              "luhn: too short or not digits fails");

        /* The Keychain, under an id no real card has. */
        int64_t test_id = -(int64_t)getpid() * 1000 - (int64_t)(time(NULL) % 1000);
        check([browser_autofill set_card_number:@"4242424242424242" for_card:test_id], "keychain: stored");
        check([[browser_autofill card_number:test_id] isEqualToString:@"4242424242424242"], "keychain: read back");
        check([browser_autofill set_card_number:@"5555555555554444" for_card:test_id]
              && [[browser_autofill card_number:test_id] isEqualToString:@"5555555555554444"], "keychain: replaced");
        [browser_autofill remove_card_number:test_id];
        check([browser_autofill card_number:test_id] == nil, "keychain: removed");

        /* Saved data. */
        browser_address addr = { .given_name = "Ian", .family_name = "Example", .organization = "Hermit OS",
                                 .street = "1 Road\nFlat 2", .city = "Town", .region = "Shire", .postal_code = "AB1 2CD",
                                 .country = "GB", .email = "ian@example.com", .phone = "+44 1234 567890" };
        int64_t a1 = browser_store_address_add(store, &addr, NULL);
        browser_card card = { .holder = "Ian Example", .last4 = "4242", .exp_month = 7, .exp_year = 2031 };
        int64_t c1 = browser_store_card_add(store, &card, NULL);
        [browser_autofill set_card_number:@"4242424242424242" for_card:c1];
        check([[browser_autofill address_summary:&addr] isEqualToString:@"Ian Example, 1 Road, Town"], "summary: address");
        card.id = c1;
        check([[browser_autofill card_summary:&card] isEqualToString:@"Card ending 4242 — Ian Example, 07/2031"], "summary: card");

        /* A page with an address form (attributes and names mixed) and a
         * card form; a password field is never a target. */
        NSString *page = [NSString stringWithFormat:@"%s/form.html", scratch];
        [@"<!DOCTYPE html><html><body>"
         @"<form id='a'><input id='fn' autocomplete='given-name'><input id='ln' name='last_name'>"
         @"<input id='em' type='email'><input id='ph' name='phone'><input id='st' autocomplete='street-address'>"
         @"<input id='ct' placeholder='City'><input id='pc' name='zip'>"
         @"<select id='co' autocomplete='country'><option value=''></option><option value='GB'>United Kingdom</option></select>"
         @"<input id='pw' type='password' name='password'></form>"
         @"<form id='c'><input id='cn' autocomplete='cc-number'><input id='ch' name='cardholder'>"
         @"<select id='cm' autocomplete='cc-exp-month'><option value='06'>06</option><option value='07'>07</option></select>"
         @"<select id='cy' autocomplete='cc-exp-year'><option value='30'>30</option><option value='31'>31</option></select>"
         @"<input id='cv' autocomplete='cc-csc'></form>"
         @"<form id='g'><label for='lf'>Username or email address</label><input id='lf' name='login' autocomplete='username'>"
         @"<input id='lp' type='password' name='password'></form>"
         @"<form id='s'><input id='se' name='email'><input id='sp' type='password'></form>"
         @"<form id='w'><input id='wu' name='email' autocomplete='username webauthn'><input id='wn' name='name'>"
         @"<input id='wt' name='phone'></form>"
         @"<input id='search' type='search' name='q'></body></html>"
            writeToFile:page atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        WKWebViewConfiguration *config = [[WKWebViewConfiguration alloc] init];
        request_sink *sink = [[request_sink alloc] init];
        sink.requests = [NSMutableArray array];
        [config.userContentController addScriptMessageHandler:sink contentWorld:WKContentWorld.defaultClientWorld
                                                         name:@AUTOFILL_HANDLER];
        [config.userContentController addUserScript:[browser_autofill user_script]];
        WKWebView *view = [[WKWebView alloc] initWithFrame:NSMakeRect(0, 0, 800, 600) configuration:config];
        NSWindow *window = [[NSWindow alloc] initWithContentRect:view.frame styleMask:NSWindowStyleMaskTitled
                                                         backing:NSBackingStoreBuffered defer:NO];
        window.contentView = view;
        [window makeKeyAndOrderFront:nil];
        [view loadFileURL:[NSURL fileURLWithPath:page] allowingReadAccessToURL:[NSURL fileURLWithPath:@(scratch)]];
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:10];
        while ((view.loading || ![run_js(view, @"typeof window.__browser_autofill_fill") isEqualToString:@"function"])
               && [deadline timeIntervalSinceNow] > 0) {
            check_spin(0.1);
        }
        check([run_js(view, @"typeof window.__browser_autofill_fill") isEqualToString:@"function"], "script: installed in the page");

        /* Focus posts a request for the whole address form, once. */
        run_js(view, @"document.getElementById('ln').focus()");
        check(wait_requests(sink, 1), "focus: a request was posted");
        NSDictionary *request = sink.requests.firstObject;
        check([request[@"kind"] isEqualToString:@"address"] && ![request[@"forced"] boolValue], "focus: an address request, not forced");
        NSSet *tokens = [NSSet setWithArray:request[@"tokens"]];
        NSSet *want = [NSSet setWithArray:@[@"given-name", @"family-name", @"email", @"tel", @"street-address", @"address-level2", @"postal-code", @"country"]];
        check([tokens isEqualToSet:want], "focus: every address field recognised, the password left out");
        if (![tokens isEqualToSet:want]) printf("     tokens: %s\n", tokens.description.UTF8String);
        check([request[@"h"] doubleValue] > 0, "focus: the field's rectangle is sent");
        run_js(view, @"document.getElementById('em').focus()");
        check_spin(0.3);
        check(sink.requests.count == 1, "focus: the same form asks only once");
        run_js(view, @"document.getElementById('search').focus()");
        check_spin(0.3);
        check(sink.requests.count == 1, "focus: a search field asks nothing");
        run_js(view, @"document.getElementById('lf').focus()");
        check_spin(0.3);
        check(sink.requests.count == 1, "login: a \"Username or email\" field marked username asks nothing");
        run_js(view, @"document.getElementById('se').focus()");
        check_spin(0.3);
        check(sink.requests.count == 1, "login: the email of a sign-in form (email + password) asks nothing");
        run_js(view, @"document.getElementById('wu').focus()");
        check_spin(0.3);
        check(sink.requests.count == 1, "login: 'username webauthn' is a login field, whatever its last token");
        run_js(view, @"document.getElementById('wn').focus()");
        check(wait_requests(sink, 2), "login: the form's other fields still ask");
        NSSet *w_ids = [NSSet setWithArray:sink.requests[1][@"tokens"]];
        check([w_ids isEqualToSet:[NSSet setWithArray:@[@"name", @"tel"]]], "login: the username field is not among those filled");
        if (![w_ids isEqualToSet:[NSSet setWithArray:@[@"name", @"tel"]]]) printf("     tokens: %s\n", w_ids.description.UTF8String);
        [sink.requests removeLastObject];
        run_js(view, @"document.getElementById('w').remove()");

        /* The card form, and the forced request of the Fill commands. */
        run_js(view, @"document.getElementById('cn').focus()");
        check(wait_requests(sink, 2) && [sink.requests[1][@"kind"] isEqualToString:@"card"], "focus: the card form asks for a card");
        run_js(view, [browser_autofill request_script:browser_autofill_address]);
        check(wait_requests(sink, 3) && [sink.requests[2][@"kind"] isEqualToString:@"address"] && [sink.requests[2][@"forced"] boolValue],
              "command: Fill Address asks again, forced, for the first address form");

        /* The menus fill the page. */
        __block NSString *script = nil;
        NSMenu *menu = [autofill menu_for_request:sink.requests[0] encrypted:YES fill:^(NSString *js) { script = js; }];
        check(menu != nil && menu.numberOfItems == 3 && [menu.itemArray[0].title isEqualToString:@"Ian Example, 1 Road, Town"],
              "menu: one address item, a separator, Edit Autofill");
        check([shared_command_ident(menu.itemArray[2]) isEqualToString:@"settings"], "menu: Edit Autofill… opens Settings");
        [NSApp sendAction:menu.itemArray[0].action to:menu.itemArray[0].target from:menu.itemArray[0]];
        check(script != nil, "menu: choosing the address gives the fill script");
        id filled = run_js(view, script ?: @"0");
        check([filled integerValue] == 8, "fill: eight address fields filled");
        if ([filled integerValue] != 8) printf("     filled=%s\n", [filled description].UTF8String);
        check([run_js(view, @"document.getElementById('ln').value") isEqualToString:@"Example"]
              && [run_js(view, @"document.getElementById('st').value") isEqualToString:@"1 Road, Flat 2"]
              && [run_js(view, @"document.getElementById('co').value") isEqualToString:@"GB"]
              && [run_js(view, @"document.getElementById('pc').value") isEqualToString:@"AB1 2CD"]
              && [run_js(view, @"document.getElementById('pw').value") isEqualToString:@""],
              "fill: values in the right fields, the select by value, the password untouched");

        script = nil;
        menu = [autofill menu_for_request:sink.requests[1] encrypted:YES fill:^(NSString *js) { script = js; }];
        check(menu.numberOfItems == 3 && [menu.itemArray[0].title hasPrefix:@"Card ending 4242"], "menu: the card");
        [NSApp sendAction:menu.itemArray[0].action to:menu.itemArray[0].target from:menu.itemArray[0]];
        check(script != nil && [script containsString:@"4242424242424242"], "menu: the number comes from the Keychain when chosen");
        filled = run_js(view, script ?: @"0");
        check([filled integerValue] == 4, "fill: number, holder, month and year filled; the CSC never");
        check([run_js(view, @"document.getElementById('cn').value") isEqualToString:@"4242424242424242"]
              && [run_js(view, @"document.getElementById('ch').value") isEqualToString:@"Ian Example"]
              && [run_js(view, @"document.getElementById('cm').value") isEqualToString:@"07"]
              && [run_js(view, @"document.getElementById('cy').value") isEqualToString:@"31"]
              && [run_js(view, @"document.getElementById('cv').value") isEqualToString:@""],
              "fill: the year select without four-digit options takes the two-digit year");

        /* Fields the page hides, and a page that has gone. */
        run_js(view, @"document.body.insertAdjacentHTML('beforeend', \"<form id='h'><input id='hn' autocomplete='name'>"
                     @"<input id='h1' autocomplete='email' style='position:absolute;left:-5000px'>"
                     @"<input id='h2' autocomplete='tel' style='opacity:0'>"
                     @"<input id='h3' autocomplete='postal-code'></form><input id='h4' autocomplete='country'>\")");
        run_js(view, @"document.getElementById('hn').focus()");
        check(wait_requests(sink, 4) && [sink.requests[3][@"tokens"] isEqual:@[@"name", @"postal-code"]],
              "hidden: fields out of sight, and fields outside the form, are not asked for");
        run_js(view, @"document.getElementById('h3').style.visibility = 'hidden'");
        script = nil;
        menu = [autofill menu_for_request:sink.requests[3] encrypted:YES fill:^(NSString *js) { script = js; }];
        [NSApp sendAction:menu.itemArray[0].action to:menu.itemArray[0].target from:menu.itemArray[0]];
        check([run_js(view, script) integerValue] == 1
              && [run_js(view, @"document.getElementById('h3').value") isEqualToString:@""],
              "hidden: a field hidden after the menu opened is not filled");
        check([run_js(view, [script stringByReplacingOccurrencesOfString:sink.requests[3][@"batch"] withString:@"1-2-3-4"])
               integerValue] == 0, "stale: an answer to a request this page did not make fills nothing");
        menu = [autofill menu_for_request:sink.requests[1] encrypted:NO fill:^(NSString *js) { (void)js; }];
        check(menu.numberOfItems == 4 && !menu.itemArray[0].enabled && [menu.itemArray[0].title containsString:@"not encrypted"],
              "menu: a page over plain HTTP gets a warning before the cards");

        /* A menu with nothing saved. */
        browser_store_card_remove(store, c1, NULL);
        [browser_autofill remove_card_number:c1];
        menu = [autofill menu_for_request:sink.requests[1] encrypted:YES fill:^(NSString *js) { (void)js; }];
        check(menu.numberOfItems == 3 && !menu.itemArray[0].enabled && [menu.itemArray[0].title isEqualToString:@"No saved cards"],
              "menu: nothing saved says so");
        check([autofill menu_for_request:@{ @"kind": @"junk" } encrypted:YES fill:^(NSString *js) { (void)js; }] == nil, "menu: an unknown kind is ignored");

        /* Firefox addresses. */
        NSString *profile = [NSString stringWithFormat:@"%s/ffprofile", scratch];
        [NSFileManager.defaultManager createDirectoryAtPath:profile withIntermediateDirectories:YES attributes:nil error:NULL];
        [@"{\"version\":1,\"addresses\":["
         @"{\"guid\":\"a\",\"given-name\":\"Ian\",\"family-name\":\"Example\",\"street-address\":\"1 Road\\nFlat 2\",\"postal-code\":\"AB1 2CD\"},"
         @"{\"guid\":\"b\",\"name\":\"Ann Other\",\"street-address\":\"2 Lane\",\"address-level2\":\"Ville\",\"address-level1\":\"ST\","
         @"\"postal-code\":\"99999\",\"country\":\"US\",\"email\":\"ann@example.com\",\"tel\":\"+1 555 0100\",\"timeCreated\":1700000000000},"
         @"{\"guid\":\"c\",\"deleted\":true},"
         @"{\"guid\":\"d\",\"organization\":\"\"}"
         @"],\"creditCards\":[{\"cc-number\":\"************4242\",\"cc-number-encrypted\":\"x\"}]}"
            writeToFile:[profile stringByAppendingPathComponent:@"autofill-profiles.json"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        NSUInteger added = 0;
        NSString *why = nil;
        check([autofill import_firefox_addresses:profile added:&added error:&why] && added == 1,
              "firefox: one new address (the duplicate, the deleted and the empty record skipped)");
        if (added != 1) printf("     added=%lu %s\n", (unsigned long)added, why.UTF8String);
        browser_address_list list = { 0 };
        browser_store_addresses(store, &list, NULL);
        check(list.count == 2 && strcmp(list.items[1].given_name, "Ann") == 0 && strcmp(list.items[1].family_name, "Other") == 0
              && strcmp(list.items[1].region, "ST") == 0 && list.items[1].created_at == 1700000000,
              "firefox: a single name split, every column over, Firefox's date kept");
        browser_address_list_free(&list);
        check([autofill import_firefox_addresses:profile added:&added error:&why] && added == 0, "firefox: a second run adds nothing");
        check([autofill import_firefox_addresses:[profile stringByAppendingString:@"-none"] added:&added error:&why] && added == 0,
              "firefox: no file is not an error");
        browser_store_address_remove(store, a1, NULL);
        browser_store_close(store);
    }
    return check_result();
}
