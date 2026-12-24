/*
 * ui_check.m — the window (src/db_window.h) built in-process on a scratch
 * database: its chrome (a titled window, no header bar), every line of
 * the plate filled once the launch check lands, the backup line's folder
 * and warning, the commands, Settings, the Vault side with and without a file; light and dark PNG
 * snapshots; the window released on close.  Needs no Screen Recording or
 * Accessibility permission.
 *
 *   ui_check <snapshot dir> [<a KDBX 3.1 file to show as the Vault database>]
 */

#import <Cocoa/Cocoa.h>

#import "app_delegate.h"
#import "db_window.h"
#import "settings_window.h"
#import "shared_commands.h"

#include "check.h"
#include "vault_proof.h"
#include "identity.h"
#include "service.h"

/* What the test asks of the delegate beyond its header. */
@interface cdb_app_delegate ()
- (cdb_service *)service;
- (cdb_window *)window;
- (void)setWindow:(cdb_window *)window;
- (cdb_settings_window *)settings;
- (NSStatusItem *)status_item;
- (void)run_app_command:(id)sender;
@end

/*
 * item_enabled — a toolbar item's state, validated now.
 *
 * Inputs:
 *   window — the window
 *   ident  — the item's identifier
 *
 * Output: true when it can be clicked.
 */
static bool
item_enabled(NSWindow *window, NSString *ident)
{
    for (NSToolbarItem *item in window.toolbar.items) {
        if ([item.itemIdentifier isEqualToString:ident]) {
            [item validate];
            return item.enabled;
        }
    }
    return false;
}

/*
 * view_with_identifier — the first view under `root` with an identifier.
 *
 * Inputs:
 *   root       — where to look
 *   identifier — the identifier
 *
 * Output: the view, or nil.
 */
static NSView *
view_with_identifier(NSView *root, NSString *identifier)
{
    if ([root.identifier isEqualToString:identifier]) {
        return root;
    }
    for (NSView *v in root.subviews) {
        NSView *found = view_with_identifier(v, identifier);
        if (found != nil) {
            return found;
        }
    }
    return nil;
}

/*
 * all_text_fits — whether every label under `root` that is shown has room
 * for all of its text, inside the window.
 *
 * Inputs:
 *   root — where to look
 *
 * Output: true when it does; each label that has not is printed.
 */
static bool
all_text_fits(NSView *root)
{
    bool fits = true;
    if ([root isKindOfClass:NSTextField.class] && !root.hiddenOrHasHiddenAncestor) {
        NSTextField *field = (NSTextField *)root;
        NSSize       need  = [field.cell cellSizeForBounds:NSMakeRect(0, 0, NSWidth(field.bounds), CGFLOAT_MAX)];
        NSView      *all   = field.window.contentView;
        fits = need.height <= NSHeight(field.bounds) + 1 && need.width <= NSWidth(field.bounds) + 1 &&
               NSContainsRect(all.bounds, [field convertRect:field.bounds toView:all]);
        if (!fits) {
            printf("  no room: %s\n", field.stringValue.UTF8String);
        }
    }
    for (NSView *v in root.subviews) {
        fits = all_text_fits(v) && fits;
    }
    return fits;
}

/*
 * snapshot — render a window, title bar included, to a PNG.
 *
 * Inputs:
 *   window — the window
 *   dir    — the folder
 *   name   — the file's name without extension
 *
 * Output: true when written.
 */
static bool
snapshot(NSWindow *window, NSString *dir, NSString *name)
{
    NSView *frame_view = window.contentView.superview;
    [frame_view layoutSubtreeIfNeeded];
    [window displayIfNeeded];
    NSBitmapImageRep *rep = [frame_view bitmapImageRepForCachingDisplayInRect:frame_view.bounds];
    [frame_view cacheDisplayInRect:frame_view.bounds toBitmapImageRep:rep];
    NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    return [png writeToFile:[dir stringByAppendingPathComponent:[name stringByAppendingString:@".png"]]
                 atomically:YES];
}

int
main(int argc, char *argv[])
{
    if (argc < 2) {
        fprintf(stderr, "usage: ui_check <snapshot dir> [<KDBX 3.1 file>]\n");
        return 2;
    }
    const char *path = check_sandbox();
    NSString   *dir  = @(argv[1]);
    [NSApplication sharedApplication];
    NSApp.activationPolicy = NSApplicationActivationPolicyAccessory;

    cdb_app_delegate *delegate = [[cdb_app_delegate alloc] init];
    NSApp.delegate = delegate;
    @autoreleasepool {               /* or its leftovers would hold the window */
        [delegate applicationDidFinishLaunching:[NSNotification notificationWithName:@"test" object:nil]];
    }
    cdb_service *s = delegate.service;
    if (s == NULL) {
        fprintf(stderr, "the service did not start\n");
        return 2;
    }

    /* The window's work runs in a pool of its own, so that the lifetime
     * check below sees the window after every autoreleased reference to it
     * has gone.                                                            */
    __weak NSWindow *weak_win = nil;
    @autoreleasepool {
        cdb_window *controller = delegate.window;
        NSWindow   *win        = controller.window;
        [controller showWindow:nil];

        check([win.title isEqualToString:@CDB_APP_NAME], "chrome: the window is titled");
        check((win.styleMask & NSWindowStyleMaskTitled) != 0 && !win.titlebarAppearsTransparent &&
              (win.styleMask & NSWindowStyleMaskFullSizeContentView) == 0 && win.titleVisibility == NSWindowTitleVisible,
              "chrome: an ordinary title bar, no header bar");
        check(![win isKindOfClass:NSPanel.class], "chrome: a window, not a panel");
        check(win.toolbar.items.count == 5 && win.toolbarStyle == NSWindowToolbarStyleExpanded &&
              win.toolbar.displayMode == NSToolbarDisplayModeIconOnly && !win.toolbar.allowsUserCustomization,
              "chrome: the toolbar");

        NSView *root = win.contentView;
        NSTextField *health = (NSTextField *)view_with_identifier(root, @"health");
        NSTextField *data   = (NSTextField *)view_with_identifier(root, @"data");
        NSTextField *when   = (NSTextField *)view_with_identifier(root, @"backup-when");
        NSTextField *where  = (NSTextField *)view_with_identifier(root, @"backup-where");
        NSTextField *last   = (NSTextField *)view_with_identifier(root, @"backup-last");
        NSTextField *peers  = (NSTextField *)view_with_identifier(root, @"peers-Shared Data");
        NSTextField *left   = (NSTextField *)view_with_identifier(root, @"leftovers-Shared Data");
        check(health && data && when && where && last && peers && left, "plate: every line is present");
        check([health.stringValue isEqualToString:@"Checking…"], "plate: the launch check shows as Checking…");
        check(view_with_identifier(root, @"status") == nil, "status: there is no status line");

        CFAbsoluteTime end = CFAbsoluteTimeGetCurrent() + 20.0;
        while (cdb_service_checking(s, cdb_shared) && CFAbsoluteTimeGetCurrent() < end) {
            check_pump(NULL, 0.05);
        }
        [controller refresh];
        check([health.stringValue hasPrefix:@"Healthy — checked "], "plate: the verdict lands as Healthy");
        check([data.stringValue isEqualToString:@"0 notes, 0 tasks, 0 tags"], "plate: the counts of an empty database");
        check([where.stringValue containsString:@"alongside the Shared Data database"] &&
              [when.stringValue isEqualToString:@"Backs up once every day"] &&
              [last.stringValue isEqualToString:@"Shared Data: No backup made yet"],
              "backups: the default folder beside the database, with its warning, the cadence, and no backup yet");
        NSString *db_dir = @(path).stringByDeletingLastPathComponent;
        check([where.stringValue hasPrefix:db_dir], "backups: the folder named is the sandbox's");
        check(item_enabled(win, @"check") && item_enabled(win, @"backup") && item_enabled(win, @"restore") &&
              item_enabled(win, @"settings"), "commands: all can run once the check is done");
        cdb_service_check_now(s, cdb_shared);
        check(!item_enabled(win, @"check") && !item_enabled(win, @"restore") && item_enabled(win, @"settings"),
              "commands: no check or restore during a check");
        end = CFAbsoluteTimeGetCurrent() + 20.0;
        while (cdb_service_busy(s, cdb_shared) && CFAbsoluteTimeGetCurrent() < end) {
            check_pump(NULL, 0.05);
        }
        cdb_service_scan_peers(s, cdb_shared);
        end = CFAbsoluteTimeGetCurrent() + 20.0;
        while (!cdb_service_scanned(s, cdb_shared) && CFAbsoluteTimeGetCurrent() < end) {
            check_pump(NULL, 0.05);
        }
        [controller refresh];
        check([peers.stringValue localizedCaseInsensitiveContainsString:@"• this app"], "connections: this process is listed as this app");
        check(left.isHiddenOrHasHiddenAncestor == (left.stringValue.length == 0),
              "connections: the leftovers line shows only when there is something to say");

        check(all_text_fits(win.contentView), "layout: window-light: no text is cut off");
        check(snapshot(win, dir, @"window-light"), "snapshot: light");
        win.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
        check(snapshot(win, dir, @"window-dark"), "snapshot: dark");
        win.appearance = nil;

        /* A wider window: the path takes fewer lines. */
        CGFloat narrow_h = NSHeight(win.frame), edge = NSMaxY(win.frame);
        [win setFrame:NSMakeRect(NSMinX(win.frame), NSMinY(win.frame), 900, narrow_h) display:YES];
        check(NSWidth(win.frame) == 900 && NSHeight(win.frame) < narrow_h && NSMaxY(win.frame) == edge,
              "resize: wider is lower, the top edge kept");
        check(all_text_fits(win.contentView), "resize: no text is cut off");
        check(snapshot(win, dir, @"window-wide"), "snapshot: wide");
        [win setFrame:NSMakeRect(NSMinX(win.frame), NSMinY(win.frame), win.minSize.width, NSHeight(win.frame))
              display:YES];
        check(NSHeight(win.frame) == narrow_h, "resize: and back");

        /* The lantern toggles the window whether or not the app is in front. */
        NSStatusBarButton *lantern = delegate.status_item.button;
        [NSApp deactivate];
        check_pump(NULL, 0.2);
        [lantern performClick:nil];
        check(!win.isVisible, "lantern: a click hides the window though the app is not in front");
        [lantern performClick:nil];
        check(win.isVisible, "lantern: and shows it again");

        /* Settings: the schedule reaches the database, and the window follows. */
        [delegate run_app_command:shared_command_menu_item(@"settings", nil)];
        cdb_settings_window *settings = delegate.settings;
        NSView    *pane   = settings.window.contentView;
        NSButton  *on     = (NSButton *)view_with_identifier(pane, @"backup-on");
        NSControl *keep   = (NSControl *)view_with_identifier(pane, @SHARED_SETTING_BACKUP_KEEP);
        NSControl *folder = (NSControl *)view_with_identifier(pane, @"folder");
        check(settings.window.isVisible && settings.window.toolbar == nil, "settings: shown, without a toolbar");
        check(on.state == NSControlStateValueOn && keep.enabled && keep.integerValue == SHARED_BACKUP_KEEP_DEFAULT,
              "settings: backups are on, with the usual number kept");
        check([folder.stringValue hasPrefix:@"In /"], "settings: the folder is named");
        NSControl *interval = (NSControl *)view_with_identifier(pane, @SHARED_SETTING_BACKUP_INTERVAL_MIN);
        check([interval.stringValue isEqualToString:@"1440"], "settings: a day, in plain digits");
        [interval sendAction:interval.action to:interval.target];
        check(cdb_policy_value(cdb_service_db(s), SHARED_SETTING_BACKUP_INTERVAL_MIN) == 1440,
              "settings: and it is read back as it is shown");
        keep.integerValue = 100000;
        [keep sendAction:keep.action to:keep.target];
        check(keep.integerValue == SHARED_BACKUP_KEEP_MAX &&
              cdb_policy_value(cdb_service_db(s), SHARED_SETTING_BACKUP_KEEP) == SHARED_BACKUP_KEEP_MAX,
              "settings: a number is held to its range and stored");
        check(all_text_fits(pane), "layout: settings: no text is cut off");
        check(snapshot(settings.window, dir, @"settings-backups"), "snapshot: Settings, Backups");
        [on performClick:nil];
        check(cdb_policy_value(cdb_service_db(s), SHARED_SETTING_BACKUP_ENABLED) == 0 && !keep.enabled,
              "settings: backups off");
        check([when.stringValue isEqualToString:@"Automatic backups are off"], "backups: the window says so");
        [on performClick:nil];
        [settings show_section:@"vault"];
        check_pump(NULL, 0.5);
        NSButton    *choose = (NSButton *)view_with_identifier(pane, @"vault-choose");
        NSButton    *forget = (NSButton *)view_with_identifier(pane, @"vault-forget");
        NSTextField *chosen = (NSTextField *)view_with_identifier(pane, @"vault-file");
        check(choose.enabled && !forget.enabled && [chosen.stringValue isEqualToString:@"None chosen yet"],
              "settings: before a Vault database is chosen, only Choose Database…");
        check(all_text_fits(pane), "layout: settings, vault: no text is cut off");
        check(snapshot(settings.window, dir, @"settings-vault"), "snapshot: Settings, Vault");
        [settings show_section:@"general"];
        check_pump(NULL, 0.5);
        check(view_with_identifier(pane, @"login") != nil, "settings: starting at login");
        check(all_text_fits(pane), "layout: settings, general: no text is cut off");
        check(snapshot(settings.window, dir, @"settings-general"), "snapshot: Settings, General");
        [settings close];
        [controller refresh];

        /* The Vault side: nothing chosen, then a file. */
        NSTextField *file   = (NSTextField *)view_with_identifier(root, @"path");
        CGFloat      top    = NSMaxY(win.frame);
        NSTextField *vault_peers = (NSTextField *)view_with_identifier(root, @"peers-Vault");
        NSString    *when_was = when.stringValue, *where_was = where.stringValue, *last_was = last.stringValue;
        check([vault_peers.stringValue isEqualToString:@"None chosen yet"], "connections: Vault's are listed on either side");
        [controller show_which:cdb_vault];
        check([when.stringValue isEqualToString:when_was] && [where.stringValue isEqualToString:where_was] &&
              [last.stringValue isEqualToString:last_was] && [peers.stringValue containsString:@"• "],
              "switch: it turns the plate alone, not Backups or Connections");
        check([health.stringValue isEqualToString:@"Not managed"] && [file.stringValue containsString:@"Settings ▸ Vault"],
              "vault: before one is chosen, the plate says where to");
        check(NSMaxY(win.frame) == top, "vault: the window keeps its top edge");
        check(all_text_fits(win.contentView), "layout: vault-none: no text is cut off");
        check(snapshot(win, dir, @"vault-none"), "snapshot: no Vault database");
        if (argc > 2) {
            NSString *vault = [db_dir stringByAppendingPathComponent:@"Master.kdbx"];
            [NSFileManager.defaultManager copyItemAtPath:@(argv[2]) toPath:vault error:NULL];
            cdb_service_set_vault(s, vault.fileSystemRepresentation);
            end = CFAbsoluteTimeGetCurrent() + 20.0;
            while ((cdb_service_checking(s, cdb_vault) || cdb_service_backing_up(s, cdb_vault)) &&
                   CFAbsoluteTimeGetCurrent() < end) {
                check_pump(NULL, 0.05);
            }
            cdb_service_scan_peers(s, cdb_vault);
            while (!cdb_service_scanned(s, cdb_vault) && CFAbsoluteTimeGetCurrent() < end) {
                check_pump(NULL, 0.05);
            }
            [controller refresh];
            [settings refresh];
            check([chosen.stringValue isEqualToString:file.stringValue] && forget.enabled,
                  "settings: the Vault file is named, and can be forgotten");
            check([health.stringValue hasPrefix:@"Structure intact — checked "],
                  "vault: the verdict claims the structure alone");
            check([data.stringValue hasPrefix:@"KDBX 3.1, AES-256"], "vault: the format");
            check([file.stringValue hasSuffix:@"/Master.kdbx"] && [where.stringValue containsString:@"/" SHARED_DB_BACKUP_DIR_NAME] &&
                  [last.stringValue containsString:@"Vault: Last backup "], "vault: the file, its folder and its first backup");
            check(all_text_fits(win.contentView), "layout: vault: no text is cut off");
            check(snapshot(win, dir, @"vault"), "snapshot: the Vault database");

            /* Vault proved other contents of the file, then these. */
            static NSString * const said[] = { @"Structure intact — changed since verified", @"Contents verified — " };
            vault_proof proof = { .when = 1700000000, .sound = true };
            for (int i = 0; i < 2; i++) {
                vault_proof_fingerprint("", 0, proof.sha256);
                if (i == 1) {
                    snprintf(proof.sha256, sizeof proof.sha256, "%s", cdb_service_sha256(s, cdb_vault));
                }
                vault_proof_add(&proof, vault.fileSystemRepresentation);
                end = CFAbsoluteTimeGetCurrent() + 20.0;
                do {
                    check_pump(NULL, 0.05);
                    [controller refresh];
                } while (![health.stringValue hasPrefix:said[i]] && CFAbsoluteTimeGetCurrent() < end);
                check([health.stringValue hasPrefix:said[i]] && all_text_fits(win.contentView),
                      i == 0 ? "vault: changed since Vault verified it, in full" : "vault: verified by Vault, in full");
            }
            check(snapshot(win, dir, @"vault-verified"), "snapshot: the Vault database, verified");

            /* A file Vault hands over during a check is taken on after it. */
            NSString *fresh = [db_dir stringByAppendingPathComponent:@"Fresh.kdbx"];
            [NSFileManager.defaultManager copyItemAtPath:vault toPath:fresh error:NULL];
            cdb_service_check_now(s, cdb_vault);
            [delegate application:NSApp openURLs:@[[NSURL fileURLWithPath:fresh]]];
            check([@(cdb_service_path(s, cdb_vault)).lastPathComponent isEqualToString:@"Master.kdbx"],
                  "vault: a file handed over waits for the check under way");
            end = CFAbsoluteTimeGetCurrent() + 20.0;
            while ((cdb_service_busy(s, cdb_vault) ||
                    ![@(cdb_service_path(s, cdb_vault)).lastPathComponent isEqualToString:@"Fresh.kdbx"]) &&
                   CFAbsoluteTimeGetCurrent() < end) {
                check_pump(NULL, 0.05);
            }
            check([@(cdb_service_path(s, cdb_vault)).lastPathComponent isEqualToString:@"Fresh.kdbx"],
                  "vault: and is then the Vault database");
        }
        [controller show_which:cdb_shared];
        check([data.stringValue hasSuffix:@"tags"], "vault: and back to the shared side");

        weak_win = win;
        [win close];
        delegate.window = nil;
    }
    check_pump(NULL, 0.2);
    check(weak_win == nil, "lifetime: the closed window is released");
    check([delegate applicationShouldTerminate:NSApp] == NSTerminateNow && delegate.service == NULL,
          "quit: the service stops");
    return check_result();
}
