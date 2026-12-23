/*
 * ui_check — shows a hostile document in the real preview window and checks
 * that nothing in it runs or takes the window elsewhere, while ordinary
 * Markdown, images and diagrams are drawn. Works on a scratch folder; the
 * window stays off the screen.
 */
#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>

#import "font_pref.h"
#import "preview_window.h"
#import "test_check.h"

/*
 * evaluate — run a script in the page and wait for its value.
 *
 * Inputs:
 *   view   — the web view
 *   script — the expression
 *
 * Output:
 *   the value, or nil when there is none within 5 seconds.
 */
static id
evaluate(WKWebView *view, NSString *script)
{
    __block id   value = nil;
    __block BOOL done  = NO;
    [view evaluateJavaScript:script completionHandler:^(id result, NSError *error) {
        (void)error;
        value = result;
        done  = YES;
    }];
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:5];
    while (!done && limit.timeIntervalSinceNow > 0) {
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
    }
    return value;
}

/*
 * wait_for — wait until an expression in the page is true.
 *
 * Inputs:
 *   view   — the web view
 *   script — the expression
 *
 * Output:
 *   NO when it is not true within 20 seconds.
 */
static BOOL
wait_for(WKWebView *view, NSString *script)
{
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:20];
    while (limit.timeIntervalSinceNow > 0) {
        if ([evaluate(view, script) boolValue]) {
            return YES;
        }
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
    }
    return NO;
}

/*
 * main — run the checks.
 *
 * Output:
 *   0 when every check passed, 1 otherwise.
 */
int
main(void)
{
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:
                         [@"ui_check." stringByAppendingString:NSUUID.UUID.UUIDString]];
        NSFileManager *files = NSFileManager.defaultManager;
        [files createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
        NSString *(^path)(NSString *) = ^(NSString *name) {
            return [dir stringByAppendingPathComponent:name];
        };
        [@"window.ran = 'file';" writeToFile:path(@"evil.js") atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        [@"<script>function render(md) { window.stolen = md; }</script>elsewhere"
            writeToFile:path(@"evil.html") atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        NSString *text = @"# A title\n\n"
            "| a | b |\n|---|---|\n| 1 | 2 |\n\n- [x] done\n\n"
            "<details><summary>More</summary>text</details>\n\n"
            "<custom>kept text</custom>\n\n"
            "[web](https://example.com/) <a id=\"bad\" href=\" java\tscript:window.ran='link'\">x</a>\n\n"
            "<img id=\"pic\" src=\"missing.png\" onerror=\"window.ran='handler'\">\n\n"
            "<svg onload=\"window.ran='svg'\"><script>window.ran='svg script'</script></svg>\n\n"
            "<iframe srcdoc=\"<script src='evil.js'></script>\"></iframe>\n\n"
            "<form action=\"evil.html\"><input type=\"text\" name=\"q\" autofocus onfocus=\"window.ran='focus'\"></form>\n\n"
            "<meta http-equiv=\"refresh\" content=\"0;url=evil.html\">\n\n"
            "<style>body { display: none }</style>\n\n"
            "```mermaid\ngraph TD; A-->B;\n```\n";
        [text writeToFile:path(@"doc.md") atomically:YES encoding:NSUTF8StringEncoding error:NULL];

        markdown_preview_window *window = [[markdown_preview_window alloc]
            init_with_file_url:[NSURL fileURLWithPath:path(@"doc.md")]];
        WKWebView *view = (WKWebView *)window.window.contentView;
        check(wait_for(view, @"document.querySelector('.mermaid svg .node') !== null"), "a mermaid diagram is drawn");
        check([evaluate(view, @"document.querySelector('#content h1').id") isEqual:@"a-title"], "a heading, with its anchor");
        check([evaluate(view, @"document.querySelectorAll('td').length") isEqual:@2], "a table");
        check([evaluate(view, @"document.querySelector('li input[type=checkbox]').checked") boolValue], "a task list");
        check([evaluate(view, @"document.querySelector('details > summary') !== null") boolValue], "harmless HTML stays");
        check([evaluate(view, @"document.body.innerText.includes('kept text')") boolValue], "an unknown element leaves its text");
        check([evaluate(view, @"document.querySelector('a[href^=https]') !== null") boolValue], "a web link stays");
        check([evaluate(view, @"document.getElementById('pic').src.endsWith('/missing.png')") boolValue], "an image stays, beside the file");

        /* The font: a family with a quote in it, which must arrive as one
         * name, then none.  Set for this process alone: the argument domain
         * is never saved. */
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        NSDictionary *arguments = [defaults volatileDomainForName:NSArgumentDomain];
        NSMutableDictionary *with_font = [NSMutableDictionary dictionaryWithDictionary:arguments];
        with_font[@"markdown_preview.font_family"] = @"A \"B\"";
        with_font[@"markdown_preview.font_size"] = @21;
        [defaults setVolatileDomain:with_font forName:NSArgumentDomain];
        evaluate(view, [font_pref_script() stringByAppendingString:@"; 0"]);
        check([evaluate(view, @"JSON.parse(document.documentElement.style.getPropertyValue('--body_font'))") isEqual:@"A \"B\""] &&
              [evaluate(view, @"getComputedStyle(document.body).fontSize") isEqual:@"21px"], "a chosen font and size reach the page");
        [defaults setVolatileDomain:arguments forName:NSArgumentDomain];
        evaluate(view, @"set_font(null, 0); 0");
        check([evaluate(view, @"getComputedStyle(document.body).fontSize") isEqual:@"16px"], "and the default comes back");

        /* Time for a handler, a refresh or a frame to act. */
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:1.0]];
        id ran = evaluate(view, @"window.ran || ''");
        check([ran isEqual:@""], "nothing in the document ran");
        check([evaluate(view, @"document.querySelectorAll('#content :is(iframe, form, script, meta, input[type=text])').length + "
                              "document.querySelectorAll('#content > style, #content > svg').length") isEqual:@0], "nothing active is left in it");
        check([evaluate(view, @"document.getElementById('bad').hasAttribute('href')") isEqual:@NO], "a javascript: link leads nowhere");

        /* The second line of defence, the policy, without the first. */
        evaluate(view, @"document.getElementById('content').insertAdjacentHTML('beforeend', "
                       "'<img src=\"missing.png\" onerror=\"window.ran=1\">'); 0");
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.5]];
        check([evaluate(view, @"window.ran || ''") isEqual:@""], "the page's policy stops a handler by itself");

        /* The window stays on the viewer. */
        evaluate(view, [NSString stringWithFormat:@"location.href = '%@'; 0",
                        [NSURL fileURLWithPath:path(@"evil.html")].absoluteString]);
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:1.0]];
        check([view.URL.lastPathComponent isEqual:@"viewer.html"] && [evaluate(view, @"window.stolen || ''") isEqual:@""],
              "no page takes the window over");

        [window close];
        [files removeItemAtPath:dir error:NULL];
        return check_result();
    }
}
