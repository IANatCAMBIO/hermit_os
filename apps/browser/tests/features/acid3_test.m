/*
 * acid3 — load the Acid3 test (http://acid3.acidtests.org/) in a WKWebView
 * configured as Browser configures its own, wait for the score to settle,
 * and print it.  `make test-acid3` runs it; a score of 100/100 passes.
 *
 * The test's page shows the score in its #score element (the number; the
 * "/100" is drawn by the page) and its #result element reports the
 * outcome; the page is polled until neither has changed for a while, or
 * until the timeout.  It needs the network.
 *
 * WebKit scores 97/100, as Safari does: tests 23, 25 and 35 assert
 * behaviour the DOM and Selectors specifications reversed after the test
 * was written (the exception createElementNS throws for a bad qualified
 * name; the root element matching :first-child), and every current engine
 * fails them.  Those three are allowed; any other failure is reported.
 *
 * Output: exit status 0 when the score is 100 or the only failures are the
 * allowed three, 1 for any other result, 2 when the page did not load in
 * time.
 */

#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>

#import "ui_util.h"
#include "user_agent.h"

/* How long the test may take, how often it is read, and how long the
 * score must stand still to count as final.                                 */
static const NSTimeInterval timeout_s = 120.0;
static const NSTimeInterval poll_s    = 0.5;
static const int            settle_polls = 12;

/* Where the test lives.                                                     */
static NSString *const acid3_url = @"http://acid3.acidtests.org/";

/*
 * main — run it.
 *
 * Output:
 *   see above.
 */
int
main(void)
{
    @autoreleasepool {
        [NSApplication sharedApplication];
        WKWebViewConfiguration *config = [[WKWebViewConfiguration alloc] init];
        char app_name[BROWSER_USER_AGENT_MAX];
        config.applicationNameForUserAgent =
            @(browser_user_agent_app_name(browser_installed_safari_version().UTF8String,
                                          app_name, sizeof app_name));
        WKWebView *view = [[WKWebView alloc] initWithFrame:NSMakeRect(0, 0, 1024, 768) configuration:config];
        NSWindow *window = [[NSWindow alloc] initWithContentRect:view.frame styleMask:NSWindowStyleMaskTitled
                                                         backing:NSBackingStoreBuffered defer:NO];
        window.contentView = view;
        /* The window comes to the front: WebKit throttles the timers of an
         * occluded page to once a second, which turns the test's few
         * seconds into a minute and a half. */
        [window makeKeyAndOrderFront:nil];
        [NSApp activateIgnoringOtherApps:YES];
        [view loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:acid3_url]]];

        __block NSString *score  = nil;
        __block NSString *result = nil;
        __block NSString *last   = nil;
        int      still    = 0;
        NSDate  *deadline = [NSDate dateWithTimeIntervalSinceNow:timeout_s];
        while (still < settle_polls && [deadline timeIntervalSinceNow] > 0) {
            [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:poll_s]];
            if (view.loading) {
                continue;
            }
            __block BOOL answered = NO;
            [view evaluateJavaScript:
                @"(function(){var s=document.getElementById('score');var r=document.getElementById('result');"
                @"return (s?s.textContent:'')+'|'+(r?r.textContent:'');})()"
                completionHandler:^(id reply, NSError *error) {
                if ([reply isKindOfClass:NSString.class]) {
                    NSRange bar = [reply rangeOfString:@"|"];
                    score  = [reply substringToIndex:bar.location];
                    result = [reply substringFromIndex:bar.location + 1];
                }
                answered = YES;
            }];
            while (!answered) {
                [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
            }
            NSString *now = [NSString stringWithFormat:@"%@|%@", score, result];
            still = [now isEqualToString:last] ? still + 1 : 0;
            last  = now;
        }
        if (score == nil || score.length == 0) {
            printf("acid3: the page did not load within %.0f s\n", timeout_s);
            return 2;
        }
        printf("acid3: score %s/100\n", score.UTF8String);
        /* The page's own report (a click on the "A"): the failures, and the
         * tests that passed but took too long. */
        __block NSString *report = nil;
        [view evaluateJavaScript:
            @"(function(){var out='';var a=window.alert;window.alert=function(m){out=m;};"
            @"try{report({shiftKey:false});}catch(e){out='report failed: '+e;}window.alert=a;return out;})()"
            completionHandler:^(id reply, NSError *error) {
            report = [reply isKindOfClass:NSString.class] ? reply : (error.localizedDescription ?: @"");
        }];
        while (report == nil) {
            [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]];
        }
        printf("%s\n", report.UTF8String);
        if ([score isEqualToString:@"100"]) {
            return 0;
        }
        /* The failures, from the report's "Test NN failed" lines. */
        NSRegularExpression *failed = [NSRegularExpression regularExpressionWithPattern:@"Test (\\d+) failed" options:0 error:NULL];
        NSMutableSet<NSString *> *tests = [NSMutableSet set];
        for (NSTextCheckingResult *m in [failed matchesInString:report options:0 range:NSMakeRange(0, report.length)]) {
            [tests addObject:[report substringWithRange:[m rangeAtIndex:1]]];
        }
        NSSet<NSString *> *spec_changed = [NSSet setWithArray:@[@"23", @"25", @"35"]];
        if (tests.count > 0 && [tests isSubsetOfSet:spec_changed]) {
            printf("acid3: the remaining failures are tests whose specifications changed after the test was written;"
                   " Safari fails the same ones.\n");
            return 0;
        }
        return 1;
    }
}
