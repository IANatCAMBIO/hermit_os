/*
 * provider_log.m — what macOS's File Provider writes in the system log.
 */
#import "provider_log.h"

#import "shared_subprocess.h"

#include "identity.h"

static NSString *const log_tool = @"/usr/bin/log";
static const NSTimeInterval log_limit = 60;

/*
 * matches — whether a pattern is found in a line, in any case.
 *
 * Inputs:
 *   pattern — the regular expression
 *   line    — the line
 *
 * Output: YES if it is.
 */
static BOOL
matches(NSString *pattern, NSString *line)
{
    return [line rangeOfString:pattern options:NSRegularExpressionSearch | NSCaseInsensitiveSearch].location !=
           NSNotFound;
}

/*
 * provider_log_kind — see provider_log.h.
 */
log_line_kind
provider_log_kind(NSString *line)
{
    if ([line containsString:@DRIVES_EXTENSION_ID] || [line containsString:@DRIVES_EXTENSION_NAME]) {
        if (matches(@"structuralVersionMismatch|itemNotFound|noSuchItem|excluded from sync", line)) {
            return log_line_plain;
        }
        if (matches(@"‼️|timed out|not responding|unsupported error|failed to start|HTTP [45]\\d\\d", line)) {
            return log_line_mount_error;
        }
    }
    return matches(@"‼️|\\b(errors?|faults?|failed|failures?|fatal)\\b|timed out|not responding", line)
               ? log_line_error : log_line_plain;
}

/*
 * provider_log_read — see provider_log.h.
 */
NSArray<NSString *> *
provider_log_read(NSInteger minutes)
{
    int status = -1;
    NSString *text = shared_subprocess_run(log_tool, @[
        @"show", @"--last", [NSString stringWithFormat:@"%ldm", (long)minutes], @"--style", @"compact",
        @"--predicate", @"subsystem == \"com.apple.FileProvider\" OR process == \"" DRIVES_EXTENSION_NAME @"\"",
    ], nil, log_limit, nil, NULL, NULL, &status);
    NSMutableArray<NSString *> *lines;

    if (text == nil || status != 0) {
        return nil;
    }
    lines = [[text componentsSeparatedByString:@"\n"] mutableCopy];
    if (lines.count > 0) {
        [lines removeObjectAtIndex:0];      /* the columns' names */
    }
    [lines removeObject:@""];
    return lines;
}
