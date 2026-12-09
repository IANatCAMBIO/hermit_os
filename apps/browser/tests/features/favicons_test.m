/*
 * favicons_test — the icon store on a local page: the page's <link
 * rel=icon> is found, downloaded, normalised and kept on disk; a lookup
 * by any URL of the host finds it, a fresh store reads it back, a host
 * is fetched once, and a page without an icon leaves nothing behind.
 * Fetch Missing Icons finds the icon from a page's HTML with no web view
 * and counts what it fetched and what has none.
 */

#import "favicons.h"
#import "look.h"

#include "check.h"

/*
 * load — load a file URL and wait for the load to finish.
 */
static void
load(WKWebView *view, NSString *path, NSString *dir)
{
    [view loadFileURL:[NSURL fileURLWithPath:path] allowingReadAccessToURL:[NSURL fileURLWithPath:dir]];
    check_wait(^int { return !view.loading && view.title != nil; }, 10);
    check_spin(0.2);
}

int
main(void)
{
    @autoreleasepool {
        [NSApplication sharedApplication];
        char scratch[1024];
        check_scratch_dir(scratch, sizeof scratch);
        NSString *dir = @(scratch);

        /* A 20 x 20 red PNG as the site's icon, bigger than the stored size
         * is not, so the normalising is exercised either way. */
        NSImage *red = [NSImage imageWithSize:NSMakeSize(20, 20) flipped:NO drawingHandler:^BOOL(NSRect rect) {
            [NSColor.redColor set];
            NSRectFill(rect);
            return YES;
        }];
        NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithData:red.TIFFRepresentation];
        [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[dir stringByAppendingPathComponent:@"icon.png"] atomically:YES];
        [@"<!DOCTYPE html><html><head><title>With icon</title><link rel=\"icon\" href=\"icon.png\" sizes=\"32x32\"></head><body>x</body></html>"
            writeToFile:[dir stringByAppendingPathComponent:@"with.html"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        [@"<!DOCTYPE html><html><head><title>No icon</title></head><body>y</body></html>"
            writeToFile:[dir stringByAppendingPathComponent:@"without.html"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];

        NSString *store_dir = [dir stringByAppendingPathComponent:@"favicons"];
        browser_favicons *favicons = [[browser_favicons alloc] init_with_directory:store_dir];
        check([NSFileManager.defaultManager fileExistsAtPath:store_dir], "store: the folder is made");
        check([favicons icon_for_url:@"https://nowhere.example/"] == nil, "lookup: nothing known for a new host");
        check([favicons icon_for_url:@"not a url"] == nil && [favicons icon_for_url:@""] == nil, "lookup: no host, no icon");
        check([browser_favicons placeholder] != nil && [browser_favicons placeholder].template, "placeholder: a template globe");

        WKWebView *view = [[WKWebView alloc] initWithFrame:NSMakeRect(0, 0, 400, 300)];
        NSWindow *window = [[NSWindow alloc] initWithContentRect:view.frame styleMask:NSWindowStyleMaskTitled
                                                         backing:NSBackingStoreBuffered defer:NO];
        window.releasedWhenClosed = NO;   /* ARC owns it; close must not release it too */
        window.contentView = view;
        [window makeKeyAndOrderFront:nil];

        /* The store files icons by host, and a file: page has none, so the
         * fetch declines it; the real path runs through a local HTTP server
         * below. */
        load(view, [dir stringByAppendingPathComponent:@"with.html"], dir);
        [favicons fetch_for_web_view:view persist:YES];
        check_spin(0.5);
        check([favicons icon_for_url:view.URL.absoluteString] == nil, "fetch: a page without a host (file:) gets no icon");

        /* The same page through a local HTTP server: the real path. */
        NSTask *server = [[NSTask alloc] init];
        server.executableURL = [NSURL fileURLWithPath:@"/usr/bin/python3"];
        /* -u: the "Serving HTTP on … port N" line must not sit in a buffer. */
        server.arguments = @[@"-I", @"-u", @"-m", @"http.server", @"--bind", @"127.0.0.1", @"0", @"--directory", dir];
        NSPipe *out = [NSPipe pipe];
        server.standardOutput = out;
        server.standardError  = out;
        NSError *launch_error = nil;
        BOOL served = [server launchAndReturnError:&launch_error];
        check(served, "server: python3 http.server started");
        NSInteger port = 0;
        if (served) {
            NSMutableString *text = [NSMutableString string];
            NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:10];
            while (port == 0 && [deadline timeIntervalSinceNow] > 0 && server.running) {
                NSData *chunk = out.fileHandleForReading.availableData;   /* blocks until the server speaks */
                [text appendString:[[NSString alloc] initWithData:chunk encoding:NSUTF8StringEncoding] ?: @""];
                NSRange r = [text rangeOfString:@"port " options:0];
                if (r.location != NSNotFound) {
                    port = [[text substringFromIndex:NSMaxRange(r)] integerValue];
                }
            }
        }
        check(port > 0, "server: a port was reported");
        if (port > 0) {
            NSString *base = [NSString stringWithFormat:@"http://127.0.0.1:%ld/", (long)port];
            [view loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:[base stringByAppendingString:@"with.html"]]]];
            check_wait(^int { return !view.loading && [view.title isEqualToString:@"With icon"]; }, 10);
            [favicons fetch_for_web_view:view persist:YES];
            check(check_wait(^int { return [favicons icon_for_url:base] != nil; }, 10), "fetch: the page's icon link was fetched and kept");
            NSImage *icon = [favicons icon_for_url:[base stringByAppendingString:@"other/page?x=1"]];
            check(icon != nil && icon.size.width == browser_look_favicon, "lookup: any URL of the host finds it, at the list size");
            NSString *file = [store_dir stringByAppendingPathComponent:@"127.0.0.1.png"];
            NSBitmapImageRep *stored = [NSBitmapImageRep imageRepWithData:[NSData dataWithContentsOfFile:file]];
            check(stored != nil && stored.pixelsWide == (NSInteger)browser_look_favicon_store && stored.pixelsHigh == (NSInteger)browser_look_favicon_store,
                  "disk: a square PNG of the stored size, named by host");
            NSColor *centre = [stored colorAtX:stored.pixelsWide / 2 y:stored.pixelsHigh / 2];
            check(centre.redComponent > 0.9 && centre.greenComponent < 0.1, "disk: the icon's pixels");
            browser_favicons *again = [[browser_favicons alloc] init_with_directory:store_dir];
            check([again icon_for_url:base] == nil, "disk: a fresh store answers from memory first (nothing yet)");
            check(check_wait(^int { return [again icon_for_url:base] != nil; }, 10), "disk: then reads it back in the background");

            /* A page without an icon on another "host" (the loopback name):
             * /favicon.ico is tried and is a 404, so nothing is kept. */
            NSString *base2 = [NSString stringWithFormat:@"http://localhost:%ld/", (long)port];
            [view loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:[base2 stringByAppendingString:@"without.html"]]]];
            check_wait(^int { return !view.loading && [view.title isEqualToString:@"No icon"]; }, 10);
            [favicons fetch_for_web_view:view persist:YES];
            check_spin(1.0);
            check([favicons icon_for_url:base2] == nil && ![NSFileManager.defaultManager fileExistsAtPath:[store_dir stringByAppendingPathComponent:@"localhost.png"]],
                  "fetch: a site without an icon keeps nothing");

            /* Fetch Missing Icons on a fresh store, no web view: the icon
             * link is read from the page's HTML; the icon-less site and a
             * file: URL count as none and skipped; a second run fetches
             * nothing new, the icon now being on disk. */
            NSString *batch_dir = [dir stringByAppendingPathComponent:@"favicons-batch"];
            browser_favicons *batch = [[browser_favicons alloc] init_with_directory:batch_dir];
            __block NSUInteger got_done = 0, got_total = 99, got_fetched = 0, got_missing = 0;
            void (^record)(NSUInteger, NSUInteger, NSUInteger, NSUInteger) = ^(NSUInteger done, NSUInteger total, NSUInteger fetched, NSUInteger missing) {
                got_done = done; got_total = total; got_fetched = fetched; got_missing = missing;
            };
            [batch fetch_for_urls:@[[base stringByAppendingString:@"with.html"], [base stringByAppendingString:@"other"],
                                    [base2 stringByAppendingString:@"without.html"], @"file:///tmp/x.html"]
                         progress:record];
            check(got_total == 2, "batch: one entry per http host, file: left out");
            check(check_wait(^int { return got_done == got_total; }, 15), "batch: every host finished");
            check(got_fetched == 1 && got_missing == 1, "batch: the page's icon fetched, the site without one counted");
            check([NSFileManager.defaultManager fileExistsAtPath:[batch_dir stringByAppendingPathComponent:@"127.0.0.1.png"]],
                  "batch: the icon is kept on disk");
            got_total = 99;
            [batch fetch_for_urls:@[[base stringByAppendingString:@"with.html"]] progress:record];
            check(check_wait(^int { return got_done == got_total; }, 10) && got_fetched == 0 && got_missing == 0,
                  "batch: a site that has its icon is not fetched again");
            [server terminate];
        }
        [window close];
    }
    return check_result();
}
