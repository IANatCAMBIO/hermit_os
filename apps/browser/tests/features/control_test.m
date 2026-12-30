/*
 * control_test — automation driven as Claude Code drives it: `curl
 * --unix-socket` against a listening controller, a tab on a local page.
 * The socket's permissions, the tab list, opening tabs, the outline and
 * its refs, typing, selecting, clicking, the page's text, eval, a
 * screenshot, the console, a dialog answered while a click waits on it,
 * cookies, history, bookmarks, the refused routes, and the switch.
 */

#import "browser_window.h"
#import "commands.h"
#import "control.h"
#import "ui_util.h"

#include "check.h"

#include <sys/socket.h>
#include <sys/un.h>

#include <sys/stat.h>

static NSString *socket_path;
static NSString *scratch_dir;

/*
 * start_curl — launch curl against the socket: a method, a path, an
 * optional JSON body; the body of the answer lands in a file, the status
 * on stdout.  It names itself as the skill does, in X-Agent.
 *
 * Output:
 *   the task, running; its standardOutput is a pipe.
 */
static NSTask *
start_curl(NSString *method, NSString *path, NSString *body, NSString *out_file)
{
    NSMutableArray<NSString *> *args = [@[@"-s", @"--unix-socket", socket_path, @"-X", method, @"-o", out_file, @"-w", @"%{http_code}",
                                          @"-H", @"X-Agent:  control test\a "] mutableCopy];
    if (body != nil) {
        [args addObjectsFromArray:@[@"-H", @"Content-Type: application/json", @"--data-binary", body]];
    }
    [args addObject:[@"http://browser" stringByAppendingString:path]];
    NSTask *task = [[NSTask alloc] init];
    task.executableURL  = [NSURL fileURLWithPath:@"/usr/bin/curl"];
    task.arguments      = args;
    task.standardOutput = [NSPipe pipe];
    [task launchAndReturnError:NULL];
    return task;
}

/*
 * finish_curl — wait for a curl to end (the run loop spinning, so the
 * controller on the main thread can answer it) and take its answer.
 *
 * Output:
 *   the status (0 when curl could not connect), the body in *body.
 */
static NSInteger
finish_curl(NSTask *task, NSString *out_file, NSData **body)
{
    check_wait(^bool { return !task.isRunning; }, 15);
    NSData *code = [[(NSPipe *)task.standardOutput fileHandleForReading] readDataToEndOfFile];
    *body = [NSData dataWithContentsOfFile:out_file] ?: [NSData data];
    [NSFileManager.defaultManager removeItemAtPath:out_file error:NULL];
    return [[NSString alloc] initWithData:code encoding:NSUTF8StringEncoding].integerValue;
}

/*
 * call — one request, answered: the status, the body as JSON when it
 * parses (else nil) and as text.
 */
static NSInteger
call(NSString *method, NSString *path, NSString *body, id *json, NSString **text)
{
    static int n;
    NSString *out  = [scratch_dir stringByAppendingFormat:@"/answer-%d", ++n];
    NSData   *data = nil;
    NSInteger status = finish_curl(start_curl(method, path, body, out), out, &data);
    if (json != NULL) {
        *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    }
    if (text != NULL) {
        *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"";
    }
    return status;
}

/*
 * ref_in — the @ref of the first outline line with a role and a name.
 *
 * Output:
 *   the ref, or 0.
 */
static NSInteger
ref_in(NSString *outline, NSString *role, NSString *name)
{
    for (NSString *line in [outline componentsSeparatedByString:@"\n"]) {
        NSRange at = [line rangeOfString:[NSString stringWithFormat:@"- %@ @", role]];
        if (at.location != NSNotFound && [line containsString:[NSString stringWithFormat:@"\"%@\"", name]]) {
            return [line substringFromIndex:NSMaxRange(at)].integerValue;
        }
    }
    return 0;
}

int
main(void)
{
    @autoreleasepool {
        [NSApplication sharedApplication];
        char scratch[1024];
        check_scratch_dir(scratch, sizeof scratch);
        scratch_dir = @(scratch);
        char *err = NULL;
        browser_store *store = browser_store_open(1, &err);
        if (store == NULL) {
            fprintf(stderr, "cannot open the store: %s\n", err);
            return 2;
        }
        browser_commands_install();
        browser_context *context = [[browser_context alloc] init_with_store:store];
        browser_control *control = context.control;
        socket_path = control.socket_path;

        NSString *page = [scratch_dir stringByAppendingPathComponent:@"page.html"];
        [@"<!DOCTYPE html><html><head><meta charset='utf-8'><title>Control test</title></head><body>"
         @"<h1>Automation</h1>"
         @"<p>This paragraph is the main text of the page, long enough for the reader to pick it as the article body.</p>"
         @"<p>A second paragraph keeps the reader honest about which container holds the words.</p>"
         @"<form onsubmit='return false'>"
         @"<label for='name'>Name</label><input id='name' type='text'>"
         @"<select id='colour'><option value='r'>Red</option><option value='g'>Green</option></select>"
         @"<input id='agree' type='checkbox' aria-label='Agree'>"
         @"<button id='go' type='button' onclick=\"document.getElementById('out').textContent = 'Clicked ' + document.getElementById('name').value\">Go</button>"
         @"<button id='ask' type='button' onclick=\"document.getElementById('out').textContent = 'Answer ' + prompt('Say something', 'default')\">Ask</button>"
         @"</form><div id='out'>nothing yet</div><a href='https://example.com/'>Example</a>"
         @"<script>console.log('hello from page'); console.warn({a: 1});</script></body></html>"
            writeToFile:page atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        NSString *page_url = [NSURL fileURLWithPath:page].absoluteString;

        /* Off by default; on, the socket is the user's alone. */
        check(!control.enabled && !control.listening, "switch: off by default, not listening");
        control.enabled = YES;
        check(control.enabled && control.listening, "switch: on, listening");
        struct stat st;
        check(stat(socket_path.fileSystemRepresentation, &st) == 0 && S_ISSOCK(st.st_mode) && (st.st_mode & 0777) == 0600,
              "socket: a socket file in the data directory, mode 0600");

        id json = nil;
        NSString *text = nil;
        check(call(@"GET", @"/", nil, &json, NULL) == 200 && [json[@"app"] isEqualToString:@"Browser"] && [json[@"tabs"] integerValue] == 0,
              "status: the app, no tabs yet");
        /* curl's parent is this program, not a shell: it is the one named,
         * after the name the request gave, its control character dropped. */
        NSString *agent = [NSString stringWithFormat:@"control test (%s, pid %d)", getprogname(), (int)getpid()];
        check([json[@"agent"] isEqualToString:agent], "status: the caller, by its X-Agent name and its process");
        if (![json[@"agent"] isEqualToString:agent]) {
            printf("     %s\n", [json[@"agent"] description].UTF8String);
        }
        check(call(@"GET", @"/tabs", nil, &json, NULL) == 200 && [json isKindOfClass:NSArray.class] && [json count] == 0, "tabs: an empty list");

        /* A tab, loaded. */
        NSString *open_body = [NSString stringWithFormat:@"{\"url\": \"%@\"}", page_url];
        NSInteger status = call(@"POST", @"/tabs", open_body, &json, NULL);
        check(status == 200 && [json[@"loaded"] boolValue] && [json[@"title"] isEqualToString:@"Control test"]
              && [json[@"url"] isEqualToString:page_url], "open: a new window with the page, answered once loaded");
        if (status != 200 || ![json[@"title"] isEqualToString:@"Control test"]) {
            printf("     %ld %s\n", (long)status, [json description].UTF8String);
        }
        NSInteger tab = [json[@"id"] integerValue];
        NSString *t = [NSString stringWithFormat:@"/tabs/%ld", (long)tab];
        check(call(@"GET", @"/tabs", nil, &json, NULL) == 200 && [json count] == 1 && [json[0][@"id"] integerValue] == tab, "tabs: the one tab");
        check([browser_window window_with_id:(NSUInteger)tab] != nil, "tabs: its number finds the window");
        check([[browser_window window_with_id:(NSUInteger)tab].automation_agent isEqualToString:agent],
              "notice: the tab automation opened names the agent driving it");

        /* The outline and its refs. */
        check(call(@"GET", [t stringByAppendingString:@"/outline"], nil, NULL, &text) == 200
              && [text containsString:@"- heading \"Automation\" level=1"] && [text containsString:@"- link @"]
              && [text containsString:@"href=\"https://example.com/\""] && [text containsString:@"- combobox @"]
              && [text containsString:@"options=[\"Red\",\"Green\"]"] && [text containsString:@"- checkbox @"]
              && [text containsString:@"checked=false"] && [text containsString:@"This paragraph is the main text"],
              "outline: heading, text, link, controls with refs and their state");
        if (![text containsString:@"- heading \"Automation\" level=1"]) {
            printf("%s\n", text.UTF8String);
        }
        NSInteger name_ref = ref_in(text, @"textbox", @"Name");
        NSInteger go_ref   = ref_in(text, @"button", @"Go");
        check(name_ref > 0 && go_ref > 0 && name_ref != go_ref, "outline: the field is named by its label, the button by its text");
        check(call(@"GET", [t stringByAppendingString:@"/outline?interactive=1"], nil, NULL, &text) == 200
              && ![text containsString:@"- text \""] && [text containsString:@"- button @"],
              "outline: interactive only leaves the text out");
        check(call(@"GET", [t stringByAppendingString:@"/outline?format=json"], nil, &json, NULL) == 200
              && [json[@"nodes"] isKindOfClass:NSArray.class] && [json[@"nodes"] count] > 5 && ![json[@"truncated"] boolValue],
              "outline: JSON nodes on request");

        /* Acting: type by ref, select by label, click, and read back. */
        check(call(@"POST", [t stringByAppendingString:@"/type"], [NSString stringWithFormat:@"{\"ref\": %ld, \"text\": \"Ada\"}", (long)name_ref], &json, NULL) == 200
              && [json[@"value"] isEqualToString:@"Ada"], "type: by ref");
        check(call(@"POST", [t stringByAppendingString:@"/select"], @"{\"selector\": \"#colour\", \"label\": \"Green\"}", &json, NULL) == 200
              && [json[@"value"] isEqualToString:@"g"], "select: by label");
        check(call(@"POST", [t stringByAppendingString:@"/click"], @"{\"selector\": \"#agree\"}", &json, NULL) == 200, "click: a checkbox by selector");
        check(call(@"POST", [t stringByAppendingString:@"/click"], [NSString stringWithFormat:@"{\"ref\": %ld}", (long)go_ref], &json, NULL) == 200
              && [json[@"name"] isEqualToString:@"Go"], "click: the button by ref");
        check(call(@"POST", [t stringByAppendingString:@"/eval"], @"{\"js\": \"return [document.getElementById('out').textContent, document.getElementById('colour').value, document.getElementById('agree').checked]\"}", &json, NULL) == 200
              && [json[@"value"] isEqualToArray:@[@"Clicked Ada", @"g", @YES]], "eval: the page saw the typing, the choice, the tick and the click");
        check(call(@"POST", [t stringByAppendingFormat:@"/type?ref=%ld&text=B&clear=false&submit=false", (long)name_ref], nil, &json, NULL) == 200
              && [json[@"value"] isEqualToString:@"AdaB"], "type: flags in the query are flags");
        check(call(@"POST", [t stringByAppendingString:@"/eval"], @"{\"js\": \"throw new Error('boom')\"}", &json, NULL) == 400
              && [json[@"error"] containsString:@"boom"], "eval: an exception is a 400 with its message");
        check(call(@"POST", [t stringByAppendingString:@"/click"], @"{\"selector\": \"#missing\"}", &json, NULL) == 400
              && [json[@"error"] containsString:@"#missing"], "click: a selector that matches nothing is refused");

        /* Reading. */
        check(call(@"GET", [t stringByAppendingString:@"/text"], nil, NULL, &text) == 200
              && [text hasPrefix:@"Automation"] && [text containsString:@"This paragraph is the main text"] && ![text containsString:@"Green"],
              "text: the main text as reader mode finds it, the form left out");
        check(call(@"GET", [t stringByAppendingString:@"/text?full=1"], nil, NULL, &text) == 200 && [text containsString:@"Clicked Ada"],
              "text: full gives everything shown");
        check(call(@"GET", [t stringByAppendingString:@"/html"], nil, NULL, &text) == 200 && [text hasPrefix:@"<html"] && [text containsString:@"id=\"out\""],
              "html: the document");
        check(call(@"GET", [t stringByAppendingString:@"/console"], nil, &json, NULL) == 200 && [json count] == 2
              && [json[0][@"text"] isEqualToString:@"hello from page"] && [json[1][@"level"] isEqualToString:@"warn"]
              && [json[1][@"text"] isEqualToString:@"{\"a\":1}"], "console: the page's lines, objects as JSON");
        check(call(@"GET", [t stringByAppendingString:@"/console?clear=1"], nil, &json, NULL) == 200
              && call(@"GET", [t stringByAppendingString:@"/console"], nil, &json, NULL) == 200 && [json count] == 0, "console: clear forgets them");
        NSData *png = nil;
        {
            NSString *out = [scratch_dir stringByAppendingPathComponent:@"shot.png"];
            NSInteger status = finish_curl(start_curl(@"GET", [t stringByAppendingString:@"/screenshot"], nil, out), out, &png);
            check(status == 200 && png.length > 100 && memcmp(png.bytes, "\x89PNG", 4) == 0, "screenshot: a PNG of the page");
            status = finish_curl(start_curl(@"GET", [t stringByAppendingString:@"/screenshot?selector=%23go"], nil, out), out, &png);
            check(status == 200 && png.length > 100 && memcmp(png.bytes, "\x89PNG", 4) == 0, "screenshot: an element's rectangle");
        }
        check(call(@"GET", [t stringByAppendingString:@"/fetch?url=data:text/plain,hello%20fetch"], nil, NULL, &text) == 200
              && [text isEqualToString:@"hello fetch"], "fetch: a resource the page can reach, as its bytes");

        /* A dialog: the click waits on it; the dialog is read and answered. */
        {
            NSString *out = [scratch_dir stringByAppendingPathComponent:@"ask"];
            NSTask *click = start_curl(@"POST", [t stringByAppendingString:@"/click"], @"{\"selector\": \"#ask\"}", out);
            __block id dialog = nil;
            check(check_wait(^bool {
                id answer = nil;
                call(@"GET", [t stringByAppendingString:@"/dialog"], nil, &answer, NULL);
                dialog = answer[@"dialog"];
                return [dialog isKindOfClass:NSDictionary.class];
            }, 10) && [dialog[@"kind"] isEqualToString:@"prompt"] && [dialog[@"message"] isEqualToString:@"Say something"]
                  && [dialog[@"default"] isEqualToString:@"default"], "dialog: the prompt is pending, with its question and default");
            check(call(@"GET", [t stringByAppendingString:@"/tabs"], nil, &json, NULL) == 404, "dialog: (a nested path is still no route)");
            check(call(@"POST", [t stringByAppendingString:@"/dialog"], @"{\"accept\": true, \"text\": \"yes\"}", &json, NULL) == 200
                  && [json[@"answered"] boolValue], "dialog: answered");
            NSData *click_body = nil;
            check(finish_curl(click, out, &click_body) == 200, "dialog: the click that opened it then returns");
            check(call(@"POST", [t stringByAppendingString:@"/eval"], @"{\"js\": \"return document.getElementById('out').textContent\"}", &json, NULL) == 200
                  && [json[@"value"] isEqualToString:@"Answer yes"], "dialog: the page got the answer");
            check(call(@"POST", [t stringByAppendingString:@"/dialog"], @"{\"accept\": true}", &json, NULL) == 409, "dialog: none pending now");
        }

        /* Navigation. */
        check(call(@"POST", [t stringByAppendingString:@"/go"], @"{\"url\": \"about:blank\"}", &json, NULL) == 200 && [json[@"loaded"] boolValue]
              && [json[@"can_go_back"] boolValue], "go: another page, loaded, history behind it");
        check(call(@"POST", [t stringByAppendingString:@"/back"], @"{}", &json, NULL) == 200 && [json[@"title"] isEqualToString:@"Control test"],
              "back: the page again");
        check(call(@"POST", [t stringByAppendingString:@"/go"], @"{\"url\": \"nonsense\"}", &json, NULL) == 400, "go: a relative URL is refused");
        check(call(@"GET", [t stringByAppendingString:@"/wait"], nil, &json, NULL) == 200 && [json[@"loaded"] boolValue], "wait: an idle tab answers at once");

        /* Bad values and idle clients harm nobody else. */
        check(call(@"POST", @"/tabs", @"{\"beside\": null}", NULL, NULL) == 404
              && call(@"POST", @"/tabs", @"{\"beside\": [1]}", NULL, NULL) == 404, "open: a beside that is no number is no tab");
        struct sockaddr_un address = { .sun_family = AF_UNIX };
        strlcpy(address.sun_path, socket_path.fileSystemRepresentation, sizeof address.sun_path);
        int idle = socket(AF_UNIX, SOCK_STREAM, 0);
        check(connect(idle, (struct sockaddr *)&address, sizeof address) == 0, "idle: a client connects and says nothing");
        CFAbsoluteTime asked = CFAbsoluteTimeGetCurrent();
        check(call(@"GET", @"/", nil, NULL, NULL) == 200 && CFAbsoluteTimeGetCurrent() - asked < 5, "idle: another is answered at once");
        close(idle);

        /* A second tab beside the first, then closed. */
        check(call(@"POST", @"/tabs", [NSString stringWithFormat:@"{\"beside\": %ld, \"url\": \"%@\"}", (long)tab, page_url], &json, NULL) == 200
              && [json[@"group"] integerValue] == tab && [json[@"id"] integerValue] != tab, "open: beside puts the tab in the same window");
        NSInteger second = [json[@"id"] integerValue];
        check(call(@"DELETE", [NSString stringWithFormat:@"/tabs/%ld", (long)second], nil, &json, NULL) == 200
              && call(@"GET", [NSString stringWithFormat:@"/tabs/%ld", (long)second], nil, &json, NULL) == 404, "close: gone");

        /* Cookies, history, bookmarks. */
        check(call(@"POST", @"/cookies", @"{\"name\": \"t\", \"value\": \"1\", \"domain\": \"example.test\", \"secure\": true}", &json, NULL) == 200
              && [json[@"secure"] boolValue], "cookies: set");
        check(call(@"GET", @"/cookies?domain=example.test", nil, &json, NULL) == 200 && [json count] == 1 && [json[0][@"name"] isEqualToString:@"t"],
              "cookies: listed by domain");
        check(call(@"GET", @"/cookies?domain=sub.example.test&name=t", nil, &json, NULL) == 200 && [json count] == 1, "cookies: a subdomain sees its parent's");
        check(call(@"DELETE", @"/cookies?domain=example.test&name=t", nil, &json, NULL) == 200 && [json[@"deleted"] integerValue] == 1
              && call(@"GET", @"/cookies?domain=example.test", nil, &json, NULL) == 200 && [json count] == 0, "cookies: deleted");
        check(call(@"DELETE", @"/cookies", nil, &json, NULL) == 400, "cookies: deleting everything needs a domain or name");

        browser_store_history_record(store, "https://visited.example/page", "Visited", 1700000000, NULL);
        check(call(@"GET", @"/history?q=visited", nil, &json, NULL) == 200 && [json count] == 1 && [json[0][@"title"] isEqualToString:@"Visited"],
              "history: searched");
        NSInteger row = [json[0][@"id"] integerValue];
        check(call(@"DELETE", [NSString stringWithFormat:@"/history/%ld", (long)row], nil, &json, NULL) == 200
              && call(@"GET", @"/history", nil, &json, NULL) == 200 && [json count] == 0, "history: a row removed");

        check(call(@"POST", @"/bookmarks", @"{\"url\": \"https://kept.example/\", \"title\": \"Kept\", \"folder\": \"Work / Clients\"}", &json, NULL) == 200
              && [json[@"id"] integerValue] > 0, "bookmarks: added in a folder path made on the way");
        NSInteger kept = [json[@"id"] integerValue];
        check(call(@"GET", @"/bookmarks?q=kept", nil, &json, NULL) == 200 && [json count] == 1
              && [json[0][@"folder"] isEqualToString:@"Work / Clients"] && ![json[0][@"is_folder"] boolValue], "bookmarks: listed with the folder's path");
        check(call(@"DELETE", [NSString stringWithFormat:@"/bookmarks/%ld", (long)kept], nil, &json, NULL) == 200
              && call(@"GET", @"/bookmarks?q=kept", nil, &json, NULL) == 200 && [json count] == 0, "bookmarks: removed");
        check(call(@"GET", @"/downloads", nil, &json, NULL) == 200 && [json isKindOfClass:NSArray.class], "downloads: a list");

        /* Refusals. */
        check(call(@"GET", @"/nothing", nil, &json, NULL) == 404 && [json[@"error"] isKindOfClass:NSString.class], "routes: unknown path is 404");
        check(call(@"DELETE", @"/tabs", nil, &json, NULL) == 405, "routes: wrong method is 405");
        check(call(@"GET", @"/tabs/999", nil, &json, NULL) == 404, "routes: a tab that is not open is 404");
        check(call(@"POST", @"/tabs", @"not json", &json, NULL) == 400 && [json[@"error"] containsString:@"JSON"], "routes: a body that is not JSON is 400");

        /* The session log: every answered request, the last one the
         * missing tab's 404; Clear empties what the popover shows, not
         * what Export writes. */
        NSArray<browser_control_entry *> *logged = control.session_log;
        browser_control_entry *last = logged.lastObject;
        check(logged.count > 20 && [last.method isEqualToString:@"GET"] && [last.path isEqualToString:@"/tabs/999"]
              && last.status == 404 && [last.agent isEqualToString:agent],
              "log: each request kept, with its path, status and agent");
        browser_control_entry *opened = nil;
        for (browser_control_entry *entry in logged) {
            if (opened == nil && [entry.method isEqualToString:@"POST"] && [entry.path isEqualToString:@"/tabs"] && entry.status == 200) {
                opened = entry;
            }
        }
        check(opened != nil && opened.tab_id == (NSUInteger)tab, "log: opening a tab names the tab it opened");
        check([[last log_line] hasSuffix:[NSString stringWithFormat:@" %@: GET /tabs/999 -> 404", agent]],
              "log: a line names the agent, the request and the status");
        check(control.shown_log.count == logged.count, "log: the popover shows everything before a Clear");
        [control clear_shown_log];
        check(control.shown_log.count == 0 && control.session_log.count == logged.count, "log: Clear empties the shown list only");
        call(@"GET", @"/", nil, NULL, NULL);
        NSString *exported = [control log_text];
        check(control.shown_log.count == 1
              && [exported componentsSeparatedByString:@"\n"].count == control.session_log.count + 1 && [exported hasSuffix:@"\n"],
              "log: requests after a Clear show again; the export has a line for every request of the session");

        /* Off: the socket goes. */
        control.enabled = NO;
        check(!control.listening && access(socket_path.fileSystemRepresentation, F_OK) != 0, "switch: off removes the socket");
        check(call(@"GET", @"/", nil, &json, NULL) == 0, "switch: nothing answers");
        browser_window *driven = [browser_window window_with_id:(NSUInteger)tab];
        check_wait(^bool { return driven.automation_agent == nil; }, 5);
        check(driven != nil && driven.automation_agent == nil, "notice: switching automation off clears it");

        for (browser_window *window in [browser_window all_windows]) {
            [window.window close];
        }
        check_spin(0.2);
        browser_store_close(store);
    }
    return check_result();
}
