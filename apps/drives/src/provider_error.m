/*
 * provider_error.m — what went wrong, in the terms macOS acts on.
 */
#import "provider_error.h"

#import "drive_client.h"

/*
 * refusal_code — which error a refusal of Google Drive's is.
 *
 * Inputs:
 *   status — the HTTP status
 *   reason — Google's word for it; may be nil
 *
 * Output: the code.
 */
static NSFileProviderErrorCode
refusal_code(NSInteger status, NSString *reason)
{
    if (status == 401) {
        return NSFileProviderErrorNotAuthenticated;
    }
    /* Google answers 403 to a full drive, to too many requests, and to a
     * file the user may not change. */
    if ([reason isEqualToString:@"storageQuotaExceeded"] || [reason isEqualToString:@"teamDriveFileLimitExceeded"]) {
        return NSFileProviderErrorInsufficientQuota;
    }
    if (status == 429 || status >= 500 || [reason hasSuffix:@"ateLimitExceeded"]) {
        return NSFileProviderErrorServerUnreachable;
    }
    return NSFileProviderErrorCannotSynchronize;
}

/*
 * provider_error — see provider_error.h.
 */
NSError *
provider_error(NSError *error, NSFileProviderItemIdentifier ident)
{
    NSFileProviderErrorCode code;

    if (error == nil || [error.domain isEqualToString:NSFileProviderErrorDomain] ||
        [error.domain isEqualToString:NSCocoaErrorDomain]) {
        return error;
    }
    if ([error.domain isEqualToString:NSURLErrorDomain] && error.code == NSURLErrorCancelled) {
        return [NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil];
    }
    if ([error.domain isEqualToString:drive_error_domain] && error.code == 404) {
        return [NSError fileProviderErrorForNonExistentItemWithIdentifier:ident];
    }
    if ([error.domain isEqualToString:google_error_domain]) {
        code = NSFileProviderErrorNotAuthenticated;
    } else if ([error.domain isEqualToString:drive_error_domain]) {
        code = refusal_code(error.code, error.userInfo[drive_error_reason]);
    } else {
        code = NSFileProviderErrorServerUnreachable;
    }
    return [NSError errorWithDomain:NSFileProviderErrorDomain code:code
                           userInfo:@{ NSLocalizedDescriptionKey : error.localizedDescription,
                                       NSUnderlyingErrorKey : error }];
}

/*
 * provider_error_make — see provider_error.h.
 */
NSError *
provider_error_make(NSFileProviderErrorCode code, NSString *why)
{
    return [NSError errorWithDomain:NSFileProviderErrorDomain code:code userInfo:@{ NSLocalizedDescriptionKey : why }];
}
