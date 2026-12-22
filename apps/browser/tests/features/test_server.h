/*
 * test_server.h — a local HTTP server for the tests that need a page with
 * a host.
 */

#ifndef BROWSER_TEST_SERVER_H
#define BROWSER_TEST_SERVER_H

#import <Foundation/Foundation.h>

#include "check.h"

/*
 * start_test_server — serve a folder on 127.0.0.1 with Python's
 * http.server, at a port of the system's choice.
 *
 * Inputs:
 *   dir  — the folder
 *   port — out: the port, 0 on failure
 *
 * Output:
 *   the running server, for the caller to terminate; nil on failure (a
 *   failed check).
 */
static inline NSTask *
start_test_server(NSString *dir, NSInteger *port)
{
    NSTask *server = [[NSTask alloc] init];
    server.executableURL = [NSURL fileURLWithPath:@"/usr/bin/python3"];
    /* -u: the "Serving HTTP on … port N" line must not sit in a buffer. */
    server.arguments = @[@"-I", @"-u", @"-m", @"http.server", @"--bind", @"127.0.0.1", @"0", @"--directory", dir];
    NSPipe *out = [NSPipe pipe];
    server.standardOutput = out;
    server.standardError  = out;
    *port = 0;
    BOOL served = [server launchAndReturnError:NULL];
    check(served, "server: python3 http.server started");
    if (!served) {
        return nil;
    }
    NSMutableString *text = [NSMutableString string];
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:10];
    while (*port == 0 && [deadline timeIntervalSinceNow] > 0 && server.running) {
        NSData *chunk = out.fileHandleForReading.availableData;   /* blocks until the server speaks */
        [text appendString:[[NSString alloc] initWithData:chunk encoding:NSUTF8StringEncoding] ?: @""];
        NSRange r = [text rangeOfString:@"port " options:0];
        if (r.location != NSNotFound) {
            *port = [[text substringFromIndex:NSMaxRange(r)] integerValue];
        }
    }
    check(*port > 0, "server: a port was reported");
    return server;
}

#endif /* BROWSER_TEST_SERVER_H */
