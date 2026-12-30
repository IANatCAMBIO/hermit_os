/*
 * issue.m — something a security audit found.
 */
#import "issue.h"

#include <CommonCrypto/CommonDigest.h>

@implementation issue

/*
 * rank — see issue.h.
 */
- (NSInteger)
rank
{
    return self.excepted_at != nil ? self.severity : self.severity + issue_high + 1;
}

/*
 * mark — see issue.h.
 */
- (NSString *)
mark
{
    NSData *text = [[NSString stringWithFormat:@"%@\n%@", self.row_id, self.basis ?: self.found] dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];

    CC_SHA256(text.bytes, (CC_LONG)text.length, digest);
    return [[NSData dataWithBytes:digest length:sizeof digest] base64EncodedStringWithOptions:0];
}

/*
 * is_about: — see issue.h.
 */
- (BOOL)
is_about:(finding *)entry
{
    /* Some findings have several issues, told apart after a tab. */
    return [self.row_id isEqualToString:entry.row_id] ||
           [self.row_id hasPrefix:[entry.row_id stringByAppendingString:@"\t"]];
}

@end

/*
 * issue_severity_text — see issue.h.
 */
NSString *
issue_severity_text(issue_severity severity)
{
    return severity == issue_high ? @"High" : severity == issue_medium ? @"Medium" : @"Low";
}
