/*
 * filter_control.m — see filter_control.h.
 */
#import "filter_control.h"

#import <NetworkExtension/NetworkExtension.h>
#import <SystemExtensions/SystemExtensions.h>

#include "identity.h"

/*
 * request_problem — why macOS refused a request, for the user.
 *
 * Inputs:
 *   error — macOS's error
 *
 * Output:
 *   the explanation.
 */
static NSString *
request_problem(NSError *error)
{
    if ([error.domain isEqualToString:OSSystemExtensionErrorDomain]) {
        switch (error.code) {
        case OSSystemExtensionErrorUnsupportedParentBundleLocation:
            return @"macOS loads the network extension only while " @SPARROW_APP_NAME " is in the Applications "
                    "folder. Move it there and open it again.";
        case OSSystemExtensionErrorMissingEntitlement:
        case OSSystemExtensionErrorCodeSignatureInvalid:
        case OSSystemExtensionErrorValidationFailed:
        case OSSystemExtensionErrorForbiddenBySystemPolicy:
            return [NSString stringWithFormat:@"macOS does not accept the network extension's signature. It has to "
                                               "be signed with a certificate, and System Integrity Protection has to "
                                               "be off. See docs/BUILD.md.\n\n%@", error.localizedDescription];
        default:
            break;
        }
    }
    return error.localizedDescription;
}

@interface filter_control () <OSSystemExtensionRequestDelegate>
@end

@implementation filter_control {
    void (^_waiting)(void);
    void (^_done)(NSString *);
}

/*
 * submit:waiting:done: — hand macOS a request.  One runs at a time; a newer
 * one takes the answers of one still under way.
 *
 * Inputs:
 *   request — the request
 *   waiting — called if it needs the user's approval, or nil
 *   done    — its outcome
 */
- (void)
submit:(OSSystemExtensionRequest *)request waiting:(void (^)(void))waiting done:(void (^)(NSString *))done
{
    _waiting = waiting;
    _done = done;
    request.delegate = self;
    [OSSystemExtensionManager.sharedManager submitRequest:request];
}

/*
 * finish: — the request under way has ended.
 *
 * Inputs:
 *   problem — nil, or what went wrong
 */
- (void)
finish:(NSString *)problem
{
    void (^done)(NSString *) = _done;

    _waiting = nil;
    _done = nil;
    if (done != nil) {
        done(problem);
    }
}

/*
 * activate:done: — see filter_control.h.
 */
- (void)
activate:(void (^)(void))waiting done:(void (^)(NSString *))done
{
    [self submit:[OSSystemExtensionRequest activationRequestForExtension:@SPARROW_EXTENSION_ID
                                                                   queue:dispatch_get_main_queue()]
         waiting:waiting done:done];
}

/*
 * deactivate: — see filter_control.h.
 */
- (void)
deactivate:(void (^)(NSString *))done
{
    [self submit:[OSSystemExtensionRequest deactivationRequestForExtension:@SPARROW_EXTENSION_ID
                                                                     queue:dispatch_get_main_queue()]
         waiting:nil done:done];
}

/*
 * request:actionForReplacingExtension:withExtension: — the one in this
 * bundle always wins, so the app and its extension are of one build.
 *
 * Inputs:
 *   request  — the activation
 *   existing — the extension macOS runs now
 *   ext      — this bundle's
 *
 * Output:
 *   replace it.
 */
- (OSSystemExtensionReplacementAction)
request:(OSSystemExtensionRequest *)request
    actionForReplacingExtension:(OSSystemExtensionProperties *)existing
                  withExtension:(OSSystemExtensionProperties *)ext
{
    return OSSystemExtensionReplacementActionReplace;
}

/*
 * requestNeedsUserApproval: — macOS is waiting for the user.
 *
 * Inputs:
 *   request — the request
 */
- (void)
requestNeedsUserApproval:(OSSystemExtensionRequest *)request
{
    if (_waiting != nil) {
        _waiting();
    }
}

/*
 * request:didFinishWithResult: — macOS has done it, or will at the next
 * restart.
 *
 * Inputs:
 *   request — the request
 *   result  — which of the two
 */
- (void)
request:(OSSystemExtensionRequest *)request didFinishWithResult:(OSSystemExtensionRequestResult)result
{
    [self finish:result == OSSystemExtensionRequestCompleted ? nil
                                                             : @"Restart the Mac to finish changing the network "
                                                                "extension."];
}

/*
 * request:didFailWithError: — macOS refused.
 *
 * Inputs:
 *   request — the request
 *   error   — why
 */
- (void)
request:(OSSystemExtensionRequest *)request didFailWithError:(NSError *)error
{
    [self finish:request_problem(error)];
}

/*
 * change_filter:done: — read the filter's configuration, which has to come
 * before every change to it, and act on it.
 *
 * Inputs:
 *   change — makes the change; it is handed the manager, and what to call
 *            with its outcome
 *   done   — nil when done, or why it could not be
 */
- (void)
change_filter:(void (^)(NEFilterManager *manager, void (^finished)(NSError *)))change done:(void (^)(NSString *))done
{
    NEFilterManager *manager = NEFilterManager.sharedManager;
    void (^finished)(NSError *) = ^(NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{ done(error.localizedDescription); });
    };

    [manager loadFromPreferencesWithCompletionHandler:^(NSError *error) {
        if (error != nil) {
            finished(error);
        } else {
            change(manager, finished);
        }
    }];
}

/*
 * switch_filter:done: — see filter_control.h.
 */
- (void)
switch_filter:(BOOL)on done:(void (^)(NSString *))done
{
    [self change_filter:^(NEFilterManager *manager, void (^finished)(NSError *)) {
        if (manager.enabled == on) {
            finished(nil);
            return;
        }
        if (on) {
            NEFilterProviderConfiguration *configuration = [[NEFilterProviderConfiguration alloc] init];

            configuration.filterSockets = YES;
            configuration.filterPackets = NO;
            manager.providerConfiguration = configuration;
            manager.localizedDescription = @SPARROW_APP_NAME;
        }
        manager.enabled = on;
        [manager saveToPreferencesWithCompletionHandler:finished];
    } done:done];
}

/*
 * forget_filter: — see filter_control.h.
 */
- (void)
forget_filter:(void (^)(NSString *))done
{
    [self change_filter:^(NEFilterManager *manager, void (^finished)(NSError *)) {
        if (manager.providerConfiguration == nil) {
            finished(nil);
            return;
        }
        [manager removeFromPreferencesWithCompletionHandler:finished];
    } done:done];
}

@end
