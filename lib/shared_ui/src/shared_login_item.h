/*
 * shared_login_item.h — starting an app at login: the state and the action
 * of the check box each app's Settings has for it.  A header alone, so that
 * only the apps that include it need the ServiceManagement framework.
 *
 * The registration belongs to the bundle that made it, and the user can
 * change it in System Settings too, so it is read, never remembered.
 */

#import <Cocoa/Cocoa.h>
#import <ServiceManagement/ServiceManagement.h>

#import "shared_ui.h"

/*
 * shared_login_item_state — whether the app is registered to start at login.
 *
 * Output: the check box's state.
 */
static inline NSControlStateValue
shared_login_item_state(void)
{
    return SMAppService.mainAppService.status == SMAppServiceStatusEnabled ? NSControlStateValueOn
                                                                           : NSControlStateValueOff;
}

/*
 * shared_login_item_toggled — the check box was clicked: register or
 * unregister the app.  A refusal (macOS wants the user to allow it first, or
 * the bundle moved) is shown, and the box says what is true afterwards.
 *
 * Inputs:
 *   box — the check box, in its new state
 */
static inline void
shared_login_item_toggled(NSButton *box)
{
    NSError *error = nil;
    BOOL on = box.state == NSControlStateValueOn;
    BOOL ok = on ? [SMAppService.mainAppService registerAndReturnError:&error]
                 : [SMAppService.mainAppService unregisterAndReturnError:&error];

    if (!ok) {
        shared_ui_notice(box.window, on ? @"Could not add the login item" : @"Could not remove the login item",
                         error.localizedDescription, nil);
    }
    box.state = shared_login_item_state();
}
