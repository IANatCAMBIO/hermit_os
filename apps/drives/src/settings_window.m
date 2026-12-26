/*
 * settings_window.m — Drives' Settings.
 */
#import "settings_window.h"

#import "app_prefs.h"
#import "credentials.h"
#import "shared_login_item.h"
#import "shared_ui.h"

#include "identity.h"
#include "look.h"

NSString *const client_changed = @"client_changed";

static NSString *const console_address = @"https://console.cloud.google.com/apis/credentials";

@implementation settings_window {
    NSButton *_login;
    NSButton *_notify;
    NSTextField *_client_id;
    NSSecureTextField *_client_secret;
}

/*
 * shared — see settings_window.h.
 */
+ (instancetype)
shared
{
    static settings_window *window;

    if (window == nil) {
        window = [[settings_window alloc] init];
    }
    return window;
}

/*
 * init — the window with its two sections.
 *
 * Output: the controller.
 */
- (instancetype)
init
{
    self = [super init];
    if (self == nil) {
        return nil;
    }
    [self install_sections:@[ [self general_section], [self google_section] ]];
    return self;
}

/*
 * general_section — starting at login, and notifications.
 *
 * Output: the section.
 */
- (shared_settings_section *)
general_section
{
    _login = [NSButton checkboxWithTitle:@"Start " @DRIVES_APP_NAME @" at login" target:self
                                  action:@selector(login_toggled:)];
    _notify = [NSButton checkboxWithTitle:@"Tell me when a mount stops answering" target:self
                                   action:@selector(notify_toggled:)];
    return [[shared_settings_section alloc]
        init_with_ident:@"general" label:@"General" symbol:@"gearshape.fill" colour:NSColor.systemGrayColor rows:@[
            _login,
            shared_ui_note(@"Mounted drives stay mounted without " @DRIVES_APP_NAME @", but only while it runs, in "
                            "the menu bar, do changes made elsewhere show up by themselves and are the mounts "
                            "checked.", shared_settings_text_w()),
            _notify,
        ]];
}

/*
 * google_section — the OAuth client.
 *
 * Output: the section.
 */
- (shared_settings_section *)
google_section
{
    NSButton *import = [NSButton buttonWithTitle:@"Read from File…" target:self action:@selector(read_file:)];
    NSGridView *grid;

    _client_id = [NSTextField textFieldWithString:@""];
    _client_secret = [[NSSecureTextField alloc] initWithFrame:NSZeroRect];
    for (NSTextField *field in @[ _client_id, _client_secret ]) {
        field.target = self;
        field.action = @selector(client_entered:);
        field.cell.sendsActionOnEndEditing = YES;
        field.lineBreakMode = NSLineBreakByTruncatingMiddle;
    }
    grid = [NSGridView gridViewWithViews:@[
        @[ [NSTextField labelWithString:@"Client ID:"], _client_id ],
        @[ [NSTextField labelWithString:@"Client secret:"], _client_secret ],
    ]];
    grid.rowAlignment = NSGridRowAlignmentFirstBaseline;
    [grid columnAtIndex:0].xPlacement = NSGridCellPlacementTrailing;
    [grid.widthAnchor constraintEqualToConstant:shared_settings_text_w()].active = YES;
    return [[shared_settings_section alloc]
        init_with_ident:@"google" label:@"Google" symbol:@"key.fill" colour:NSColor.systemBlueColor rows:@[
            shared_ui_note(@DRIVES_APP_NAME @" signs in to Google as an app of your own: an OAuth client of the type "
                            "“Desktop app” with the Google Drive API switched on. The User Guide says how to make "
                            "one. It is kept in your keychain.", shared_settings_text_w()),
            grid,
            [NSStackView stackViewWithViews:@[ import, shared_ui_link(@"Open Google Cloud Console", self,
                                                                      @selector(open_console:)) ]],
        ]];
}

/*
 * section_shown: — bring the section up to date.
 *
 * Inputs:
 *   ident — the section
 */
- (void)
section_shown:(NSString *)ident
{
    if ([ident isEqualToString:@"general"]) {
        _login.state = shared_login_item_state();
        _notify.state = app_prefs_notify() ? NSControlStateValueOn : NSControlStateValueOff;
    } else {
        [self show_client:[credentials load]];
    }
}

/*
 * show_client: — put a client in the fields.
 *
 * Inputs:
 *   client — the client
 */
- (void)
show_client:(credentials *)client
{
    _client_id.stringValue = client.client_id ?: @"";
    _client_secret.stringValue = client.client_secret ?: @"";
}

/*
 * login_toggled: — start at login, or not.
 *
 * Inputs:
 *   sender — the check box
 */
- (void)
login_toggled:(NSButton *)sender
{
    shared_login_item_toggled(sender);
}

/*
 * notify_toggled: — notifications, or none.
 *
 * Inputs:
 *   sender — the check box
 */
- (void)
notify_toggled:(NSButton *)sender
{
    app_prefs_set_notify(sender.state == NSControlStateValueOn);
}

/*
 * store: — keep a client.  A sign-in belongs to the client it was made with,
 * so with another one the user has to sign in again.
 *
 * Inputs:
 *   client — the client
 */
- (void)
store:(credentials *)client
{
    credentials *before = [credentials load];
    NSError *error = nil;

    if ([client.client_id isEqualToString:before.client_id ?: @""] &&
        [client.client_secret isEqualToString:before.client_secret ?: @""]) {
        return;
    }
    client.refresh_token = [client.client_id isEqualToString:before.client_id ?: @""] ? before.refresh_token : nil;
    if (![client save:&error]) {
        shared_ui_notice(self.window, @"The Google client was not stored", error.localizedDescription, nil);
    }
    [NSNotificationCenter.defaultCenter postNotificationName:client_changed object:nil];
}

/*
 * client_entered: — a field was filled in.
 *
 * Inputs:
 *   sender — the field
 */
- (void)
client_entered:(id)sender
{
    NSCharacterSet *blank = NSCharacterSet.whitespaceAndNewlineCharacterSet;
    credentials *client = [[credentials alloc] init];

    client.client_id = [_client_id.stringValue stringByTrimmingCharactersInSet:blank];
    client.client_secret = [_client_secret.stringValue stringByTrimmingCharactersInSet:blank];
    [self store:client];
}

/*
 * read_file: — Read from File…: the JSON file Google offers for download.
 *
 * Inputs:
 *   sender — the button
 */
- (void)
read_file:(id)sender
{
    shared_ui_pick_path(SharedPickOpenFile, @"Choose the client file downloaded from Google", @"Read",
                        @[ UTTypeJSON ], nil, nil, ^(NSString *path) {
        NSData *data = path != nil ? [NSData dataWithContentsOfFile:path] : nil;
        credentials *client = [[credentials alloc] init];

        if (path == nil) {
            return;
        }
        if (data == nil || ![client read_client_file:data]) {
            shared_ui_notice(self.window, @"This is not a client file",
                             @"It has to be the JSON file of an OAuth client of the type “Desktop app”.", nil);
            return;
        }
        [self show_client:client];
        [self store:client];
    });
}

/*
 * open_console: — Google's page for clients.
 *
 * Inputs:
 *   sender — the link
 */
- (void)
open_console:(id)sender
{
    [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:console_address]];
}

@end
