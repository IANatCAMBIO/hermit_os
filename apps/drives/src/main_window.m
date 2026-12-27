/*
 * main_window.m — Drives' window and what its commands do.
 */
#import "main_window.h"

#import "credentials.h"
#import "drive_pane.h"
#import "google_sign_in.h"
#import "mount_links.h"
#import "settings_window.h"
#import "shared_commands.h"
#import "shared_menu_bar.h"
#import "shared_ui.h"

#include "identity.h"
#include "look.h"

/* System Settings ▸ General ▸ Login Items & Extensions. */
static NSString *const extensions_pane = @"x-apple.systempreferences:com.apple.LoginItems-Settings.extension";

@interface main_window () <NSToolbarDelegate, NSSearchFieldDelegate>
@end

@implementation main_window {
    drive_library *_library;
    drive_pane *_pane;
    NSSearchToolbarItem *_search;
    NSTextField *_status;
    NSTextField *_message;

    NSStackView *_empty;            /* in place of the list while signed out */
    NSTextField *_empty_title;
    NSTextField *_empty_text;
    NSButton *_empty_button;

    google_sign_in *_sign_in;
    BOOL _signing_in;
    NSMutableSet<NSString *> *_busy;    /* the row_ids being mounted or unmounted */
    BOOL _tell_not_allowed;             /* a drive was just mounted: say so if it is off */
}

/*
 * init_with_library: — see main_window.h.
 */
- (instancetype)
init_with_library:(drive_library *)library
{
    NSWindow *window = [[shared_menu_bar_window alloc]
        initWithContentRect:NSMakeRect(0, 0, look_window_w, look_window_h)
                  styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable |
                            NSWindowStyleMaskResizable
                    backing:NSBackingStoreBuffered
                      defer:NO];
    __weak main_window *weak_self;

    self = [super initWithWindow:window];
    if (self == nil) {
        return nil;
    }
    weak_self = self;
    _library = library;
    _sign_in = [[google_sign_in alloc] init];
    _busy = [NSMutableSet set];
    window.title = @DRIVES_APP_NAME;
    window.minSize = NSMakeSize(look_window_min_w, look_window_min_h);
    window.releasedWhenClosed = NO;
    window.tabbingMode = NSWindowTabbingModeDisallowed;
    [self build_layout];
    [self build_toolbar];
    [window center];
    window.frameAutosaveName = @"main";
    _pane.activated = ^{
        [weak_self open_selected];
    };
    _pane.selection_changed = ^{
        [weak_self.window.toolbar validateVisibleItems];
    };
    library.changed = ^{
        [weak_self show_library];
    };
    [NSNotificationCenter.defaultCenter addObserver:library selector:@selector(refresh) name:client_changed object:nil];
    [self show_library];
    return self;
}

/* ── Building ───────────────────────────────────────────────────────────── */

/*
 * build_layout — the list, what stands in its place, and the status bar.
 */
- (void)
build_layout
{
    NSView *root = self.window.contentView;
    NSView *bar = [[NSView alloc] initWithFrame:NSZeroRect];
    NSBox *rule = [[NSBox alloc] initWithFrame:NSZeroRect];

    _pane = [[drive_pane alloc] init];
    rule.boxType = NSBoxSeparator;
    for (NSView *view in @[ _pane.view, rule, bar ]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [root addSubview:view];
        [view.leadingAnchor constraintEqualToAnchor:root.leadingAnchor].active = YES;
        [view.trailingAnchor constraintEqualToAnchor:root.trailingAnchor].active = YES;
    }
    [self build_empty];
    [root addSubview:_empty];
    _status = shared_ui_status_label(bar, bar.centerYAnchor, NSTextAlignmentLeft);
    _message = shared_ui_status_label(bar, bar.centerYAnchor, NSTextAlignmentRight);
    [NSLayoutConstraint activateConstraints:@[
        [_pane.view.topAnchor constraintEqualToAnchor:root.topAnchor],
        [rule.topAnchor constraintEqualToAnchor:_pane.view.bottomAnchor],
        [rule.heightAnchor constraintEqualToConstant:1],
        [bar.topAnchor constraintEqualToAnchor:rule.bottomAnchor],
        [bar.bottomAnchor constraintEqualToAnchor:root.bottomAnchor],
        [bar.heightAnchor constraintEqualToConstant:shared_look_status_h],
        [_status.leadingAnchor constraintEqualToAnchor:bar.leadingAnchor constant:shared_look_status_inset],
        [_message.leadingAnchor constraintGreaterThanOrEqualToAnchor:_status.trailingAnchor
                                                            constant:shared_look_status_inset],
        [_message.trailingAnchor constraintEqualToAnchor:bar.trailingAnchor constant:-shared_look_status_inset],
        [_empty.centerXAnchor constraintEqualToAnchor:_pane.view.centerXAnchor],
        [_empty.centerYAnchor constraintEqualToAnchor:_pane.view.centerYAnchor],
    ]];
}

/*
 * build_empty — what the window says while there is nothing to list: the
 * icon, a line or two, and the button for the next step.
 */
- (void)
build_empty
{
    _empty_title = [NSTextField labelWithString:@""];
    _empty_title.font = [NSFont boldSystemFontOfSize:NSFont.systemFontSize + 2];
    _empty_text = shared_ui_note(@"", look_empty_w);
    _empty_text.alignment = NSTextAlignmentCenter;
    _empty_button = [NSButton buttonWithTitle:@"" target:self action:@selector(next_step:)];
    _empty = shared_ui_vstack(@[ shared_ui_image_view(shared_ui_app_icon(@"app_icon.icns", look_empty_icon),
                                                      look_empty_icon, look_empty_icon),
                                 _empty_title, _empty_text, _empty_button ], look_empty_gap);
    _empty.alignment = NSLayoutAttributeCenterX;
}

/*
 * build_toolbar — the commands' buttons and the search field.
 */
- (void)
build_toolbar
{
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"drives"];

    toolbar.delegate = self;
    toolbar.displayMode = NSToolbarDisplayModeIconOnly;
    toolbar.allowsUserCustomization = NO;
    self.window.toolbarStyle = NSWindowToolbarStyleExpanded;
    self.window.toolbar = toolbar;
}

/*
 * toolbarDefaultItemIdentifiers: — the buttons, left to right.
 *
 * Inputs:
 *   toolbar — the toolbar
 *
 * Output: the identifiers, the commands' own.
 */
- (NSArray<NSToolbarItemIdentifier> *)
toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar
{
    return @[ @"mount", @"mount-read-only", @"unmount", @"remount", NSToolbarSpaceItemIdentifier, @"reveal", @"link",
              NSToolbarSpaceItemIdentifier, @"refresh", @"activity", NSToolbarFlexibleSpaceItemIdentifier, @"search" ];
}

/*
 * toolbarAllowedItemIdentifiers: — the same.
 *
 * Inputs:
 *   toolbar — the toolbar
 *
 * Output: the identifiers.
 */
- (NSArray<NSToolbarItemIdentifier> *)
toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar
{
    return [self toolbarDefaultItemIdentifiers:toolbar];
}

/*
 * toolbar:itemForItemIdentifier:willBeInsertedIntoToolbar: — a command's
 * button, or the search field.
 *
 * Inputs:
 *   toolbar  — the toolbar
 *   ident    — the identifier
 *   inserted — whether it goes in the toolbar
 *
 * Output: the item.
 */
- (NSToolbarItem *)
toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSToolbarItemIdentifier)ident
willBeInsertedIntoToolbar:(BOOL)inserted
{
    if (![ident isEqualToString:@"search"]) {
        return shared_command_toolbar_item(ident);
    }
    _search = [[NSSearchToolbarItem alloc] initWithItemIdentifier:ident];
    _search.searchField.delegate = self;
    _search.searchField.placeholderString = @"Search";
    [_search.searchField.widthAnchor constraintLessThanOrEqualToConstant:shared_look_toolbar_search_w].active = YES;
    return _search;
}

/*
 * controlTextDidChange: — the search has been typed in.
 *
 * Inputs:
 *   note — the notification, from the search field
 */
- (void)
controlTextDidChange:(NSNotification *)note
{
    _pane.search = _search.searchField.stringValue;
}

/* ── Showing ────────────────────────────────────────────────────────────── */

/*
 * show_library — show the drives as they are now.
 */
- (void)
show_library
{
    BOOL empty = _library.drives.count == 0;

    [_pane show_rows:_library.drives];
    _pane.view.hidden = empty;
    _empty.hidden = !empty;
    if (_library.has_client) {
        _empty_title.stringValue = _signing_in ? @"Signing in…" : @"Sign in to see your drives";
        _empty_text.stringValue = _signing_in ? @"Agree to it on Google’s page in your browser."
                                              : @"Google’s page opens in your browser.";
        _empty_button.title = _signing_in ? @"Cancel" : @"Sign In to Google…";
    } else {
        _empty_title.stringValue = @"Your Google Drive, as folders on this Mac";
        _empty_text.stringValue = @"First, enter the Google client that " @DRIVES_APP_NAME @" is to sign in with.";
        _empty_button.title = @"Open Settings…";
    }
    if (_library.problem != nil) {
        shared_ui_status_show(_status, _library.problem.localizedDescription, NO);
    } else if (!_library.signed_in) {
        shared_ui_status_show(_status, @"Not signed in", NO);
    } else {
        shared_ui_status_show(_status, [_pane summary], NO);
    }
    [self.window.toolbar validateVisibleItems];
    if (self.shown != nil) {
        self.shown();
    }
    if (_tell_not_allowed && _busy.count == 0) {
        for (drive_record *drive in _library.drives) {
            if (drive.mount != nil && !drive.mount.allowed) {
                _tell_not_allowed = NO;
                [self explain_not_allowed];
                break;
            }
        }
    }
}

/*
 * explain_not_allowed — say that macOS keeps the mounts off until the user
 * allows them, and offer to go there.
 */
- (void)
explain_not_allowed
{
    shared_ui_confirm(self.window, @"Allow " @DRIVES_APP_NAME @" in System Settings",
                      @"macOS keeps a new app’s drives off until you allow them. Under General ▸ Login Items & "
                       "Extensions, open File Providers and switch " @DRIVES_APP_NAME @" on.",
                      @"Open System Settings", NO, ^(BOOL confirmed) {
        if (confirmed) {
            [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:extensions_pane]];
        }
    });
}

/*
 * next_step: — the button in the empty window.
 *
 * Inputs:
 *   sender — the button
 */
- (void)
next_step:(id)sender
{
    if (_signing_in) {
        [_sign_in cancel];
    } else if (_library.has_client) {
        [self sign_in];
    } else {
        [settings_window.shared show_section:@"google"];
        [settings_window.shared showWindow:nil];
    }
}

/* ── The account ────────────────────────────────────────────────────────── */

/*
 * sign_in — have the user sign in, in the browser.
 */
- (void)
sign_in
{
    _signing_in = YES;
    [_sign_in start:^(NSURL *page) {
        [NSWorkspace.sharedWorkspace openURL:page];
    } done:^(NSError *error) {
        self->_signing_in = NO;
        if (error == nil) {
            [self->_library signed_in_again];
            [NSApp activate];
        } else if (error.code != NSUserCancelledError) {
            shared_ui_notice(self.window, @"You are not signed in", error.localizedDescription, nil);
        }
        [self show_library];
    }];
    [self show_library];
}

/*
 * sign_out — forget the sign-in, after asking.
 */
- (void)
sign_out
{
    shared_ui_confirm(self.window, @"Sign out of Google?",
                      @"Mounted drives stay, but files that are not on this Mac yet cannot be opened until you sign in "
                       "again.", @"Sign Out", NO, ^(BOOL confirmed) {
        credentials *stored = [credentials load];
        NSError *error = nil;

        if (!confirmed) {
            return;
        }
        stored.refresh_token = nil;
        if (![stored save:&error]) {
            shared_ui_notice(self.window, @"You are still signed in", error.localizedDescription, nil);
        }
        [self->_library refresh];
    });
}

/* ── The drives ─────────────────────────────────────────────────────────── */

/*
 * selected_drives: — the drives selected, mounted or not, that nothing is
 * being done to.
 *
 * Inputs:
 *   mounted — which of the two
 *
 * Output: the drives.
 */
- (NSArray<drive_record *> *)
selected_drives:(BOOL)mounted
{
    NSMutableArray<drive_record *> *drives = [NSMutableArray array];

    for (drive_record *drive in _pane.selected) {
        if ((drive.mount != nil) == mounted && ![_busy containsObject:drive.row_id]) {
            [drives addObject:drive];
        }
    }
    return drives;
}

/*
 * begin:drive: — note that something is being done to a drive.
 *
 * Inputs:
 *   doing — what: @"Mounting"
 *   drive — the drive
 */
- (void)
begin:(NSString *)doing drive:(drive_record *)drive
{
    [_busy addObject:drive.row_id];
    shared_ui_status_show(_message, [NSString stringWithFormat:@"%@ “%@”…", doing, drive.name], NO);
    [self.window.toolbar validateVisibleItems];
}

/*
 * finished:drive:kept:error: — note that it is done.
 *
 * Inputs:
 *   did   — what was done: @"mounted"
 *   drive — the drive
 *   kept  — the folder of changes Google Drive has not got, or nil
 *   error — why it failed, or nil
 */
- (void)
finished:(NSString *)did drive:(drive_record *)drive kept:(NSString *)kept error:(NSError *)error
{
    [_busy removeObject:drive.row_id];
    [self.window.toolbar validateVisibleItems];
    if (error != nil) {
        shared_ui_status_show(_message, nil, NO);
        shared_ui_notice(self.window, [NSString stringWithFormat:@"“%@” was not %@", drive.name, did],
                         error.localizedDescription, nil);
    } else {
        shared_ui_status_show(_message, [NSString stringWithFormat:@"“%@” %@", drive.name, did], YES);
    }
    if (kept != nil) {
        shared_ui_notice(self.window, @"Some changes had not reached Google Drive",
                         [@"macOS has kept them in this folder: " stringByAppendingString:kept], ^{
            shared_ui_open_in_files(@[ [NSURL fileURLWithPath:kept] ]);
        });
    }
}

/*
 * mount_selected: — mount the drives selected.
 *
 * Inputs:
 *   writable — whether their files can be changed
 */
- (void)
mount_selected:(BOOL)writable
{
    for (drive_record *drive in [self selected_drives:NO]) {
        [self begin:@"Mounting" drive:drive];
        [_library mount:drive writable:writable done:^(NSError *error) {
            self->_tell_not_allowed = error == nil;
            [self finished:@"mounted" drive:drive kept:nil error:error];
        }];
    }
}

/*
 * unmount_selected — unmount the drives selected.
 */
- (void)
unmount_selected
{
    for (drive_record *drive in [self selected_drives:YES]) {
        [self begin:@"Unmounting" drive:drive];
        [_library unmount:drive.mount done:^(NSString *kept, NSError *error) {
            [self finished:@"unmounted" drive:drive kept:kept error:error];
        }];
    }
}

/*
 * remount_drive: — unmount a drive and mount it again.
 *
 * Inputs:
 *   drive — the drive
 */
- (void)
remount_drive:(drive_record *)drive
{
    [self begin:@"Remounting" drive:drive];
    [_library remount:drive.mount done:^(NSString *kept, NSError *error) {
        [self finished:@"remounted" drive:drive kept:kept error:error];
    }];
}

/*
 * remount: — see main_window.h.
 */
- (void)
remount:(NSString *)ident
{
    for (drive_record *drive in _library.drives) {
        if ([drive.mount.ident isEqualToString:ident] && ![_busy containsObject:drive.row_id]) {
            [self remount_drive:drive];
        }
    }
}

/*
 * reveal_selected — open the mounts selected in Files.
 */
- (void)
reveal_selected
{
    for (drive_record *drive in [self selected_drives:YES]) {
        if (!drive.mount.allowed) {
            [self explain_not_allowed];
            return;
        }
        if (drive.mount.folder != nil) {
            shared_ui_open_in_files(@[ [NSURL fileURLWithPath:drive.mount.folder] ]);
        }
    }
}

/*
 * open_selected — a double-click or Return: open what is mounted, mount what
 * is not.
 */
- (void)
open_selected
{
    [self reveal_selected];
    [self mount_selected:YES];
}

/*
 * link_selected — ask where to put a link to the mount selected.
 */
- (void)
link_selected
{
    mount_record *mount = [self selected_drives:YES].firstObject.mount;
    NSString *before = mount_link(mount.ident);

    shared_ui_pick_path(SharedPickSaveFile, @"Choose where to put a link to this drive", @"Make Link", nil,
                        before.stringByDeletingLastPathComponent ?: NSHomeDirectory(),
                        before.lastPathComponent ?: mount.name, ^(NSString *path) {
        NSError *error = nil;

        if (path != nil && !mount_link_set(mount.ident, path, mount.folder, &error)) {
            shared_ui_notice(self.window, @"The link was not made", error.localizedDescription, nil);
        }
        [self->_library refresh];
    });
}

/*
 * unlink_selected — take the links of the mounts selected away.
 */
- (void)
unlink_selected
{
    for (drive_record *drive in [self selected_drives:YES]) {
        NSError *error = nil;

        if (!mount_link_remove(drive.mount.ident, &error)) {
            shared_ui_notice(self.window, @"The link was not removed", error.localizedDescription, nil);
        }
    }
    [_library refresh];
}

/* ── The commands ───────────────────────────────────────────────────────── */

/*
 * run_mount — Mount.
 *
 * Inputs:
 *   target — the main_window
 *   sender — the item
 */
static void
run_mount(id target, id sender)
{
    [target mount_selected:YES];
}

/*
 * run_mount_read_only — Mount Read Only.
 *
 * Inputs:
 *   target — the main_window
 *   sender — the item
 */
static void
run_mount_read_only(id target, id sender)
{
    [target mount_selected:NO];
}

/*
 * run_unmount — Unmount.
 *
 * Inputs:
 *   target — the main_window
 *   sender — the item
 */
static void
run_unmount(id target, id sender)
{
    [target unmount_selected];
}

/*
 * run_remount — Remount.
 *
 * Inputs:
 *   target — the main_window
 *   sender — the item
 */
static void
run_remount(id target, id sender)
{
    for (drive_record *drive in [target selected_drives:YES]) {
        [target remount_drive:drive];
    }
}

/*
 * run_reveal — Show in Files.
 *
 * Inputs:
 *   target — the main_window
 *   sender — the item
 */
static void
run_reveal(id target, id sender)
{
    [target reveal_selected];
}

/*
 * run_link — Make Link….
 *
 * Inputs:
 *   target — the main_window
 *   sender — the item
 */
static void
run_link(id target, id sender)
{
    [target link_selected];
}

/*
 * run_unlink — Remove Link.
 *
 * Inputs:
 *   target — the main_window
 *   sender — the item
 */
static void
run_unlink(id target, id sender)
{
    [target unlink_selected];
}

/*
 * run_refresh — Refresh.
 *
 * Inputs:
 *   target — the main_window
 *   sender — the item
 */
static void
run_refresh(id target, id sender)
{
    main_window *window = target;

    [window->_library refresh];
}

/*
 * run_search — Search: put the cursor in the search field.
 *
 * Inputs:
 *   target — the main_window
 *   sender — the item
 */
static void
run_search(id target, id sender)
{
    main_window *window = target;

    [window->_search beginSearchInteraction];
}

/*
 * run_account — Sign In to Google… or Sign Out….
 *
 * Inputs:
 *   target — the main_window
 *   sender — the item
 */
static void
run_account(id target, id sender)
{
    main_window *window = target;

    if (window->_library.signed_in) {
        [window sign_out];
    } else {
        [window showWindow:nil];
        [window next_step:nil];
    }
}

/*
 * can_mount — whether a drive that is not mounted is selected.
 *
 * Inputs:
 *   target — the main_window
 *   item   — the item
 *   state  — the command's look, to adjust
 *
 * Output: YES if the command can run.
 */
static BOOL
can_mount(id target, id item, SharedCommandState *state)
{
    main_window *window = target;

    return window->_library.signed_in && [window selected_drives:NO].count > 0;
}

/*
 * can_use_mount — whether a mounted drive is selected.
 *
 * Inputs:
 *   target — the main_window
 *   item   — the item
 *   state  — the command's look, to adjust
 *
 * Output: YES if the command can run.
 */
static BOOL
can_use_mount(id target, id item, SharedCommandState *state)
{
    return [target selected_drives:YES].count > 0;
}

/*
 * can_link — whether one mounted drive is selected.
 *
 * Inputs:
 *   target — the main_window
 *   item   — the item
 *   state  — the command's look, to adjust
 *
 * Output: YES if the command can run.
 */
static BOOL
can_link(id target, id item, SharedCommandState *state)
{
    NSArray<drive_record *> *drives = [target selected_drives:YES];

    return drives.count == 1 && drives[0].mount.folder != nil;
}

/*
 * can_unlink — whether a drive with a link is selected.
 *
 * Inputs:
 *   target — the main_window
 *   item   — the item
 *   state  — the command's look, to adjust
 *
 * Output: YES if the command can run.
 */
static BOOL
can_unlink(id target, id item, SharedCommandState *state)
{
    return [[[target selected_drives:YES] valueForKey:@"link"] indexOfObjectPassingTest:
        ^BOOL(id link, NSUInteger index, BOOL *stop) {
            return link != NSNull.null;
        }] != NSNotFound;
}

/*
 * can_account — whether no sign-in is under way; names what a click will do.
 *
 * Inputs:
 *   target — the main_window
 *   item   — the item
 *   state  — the command's look, to adjust
 *
 * Output: YES if the command can run.
 */
static BOOL
can_account(id target, id item, SharedCommandState *state)
{
    main_window *window = target;

    if (window->_library.signed_in) {
        shared_command_state_set(state, @"Sign Out…", nil, NO);
    }
    return !window->_signing_in;
}

static const shared_command_handler_t handlers[] = {
    { @"mount", run_mount, can_mount },
    { @"mount-read-only", run_mount_read_only, can_mount },
    { @"unmount", run_unmount, can_use_mount },
    { @"remount", run_remount, can_use_mount },
    { @"reveal", run_reveal, can_use_mount },
    { @"link", run_link, can_link },
    { @"remove-link", run_unlink, can_unlink },
    { @"refresh", run_refresh, NULL },
    { @"search", run_search, NULL },
    { @"account", run_account, can_account },
};
static const size_t handler_count = sizeof(handlers) / sizeof(handlers[0]);

/*
 * run_command: — see main_window.h.
 */
- (void)
run_command:(id)sender
{
    shared_command_run(handlers, handler_count, self, sender);
}

/*
 * validate_command: — see main_window.h.
 */
- (BOOL)
validate_command:(id)item
{
    return shared_command_validate(handlers, handler_count, self, item, NULL);
}

@end
