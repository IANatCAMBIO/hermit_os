/*
 * ui_check.m — the window (src/db_window.h) built in-process on a scratch
 * database: its chrome (a titled window, no header bar), every line of
 * the plate filled once the launch check lands, the backup line's folder
 * and warning, the login row, the Vault side with and without a file; light and dark PNG
 * snapshots; the window released on close.  Needs no Screen Recording or
 * Accessibility permission.
 *
 *   ui_check <snapshot dir> [<a KDBX 3.1 file to show as the Vault database>]
 */

#import <Cocoa/Cocoa.h>

#import "db_window.h"

#include "check.h"
#include "vault_proof.h"
#include "identity.h"
#include "service.h"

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

    cdb_service_hooks hooks = { 0 };
    char             *err   = NULL;
    cdb_service      *s     = cdb_service_start(&hooks, NULL, &err);
    if (s == NULL) {
        fprintf(stderr, "cannot start the service: %s\n", err != NULL ? err : "?");
        return 2;
    }

    /* The window's work runs in a pool of its own, so that the lifetime
     * check below sees the window after every autoreleased reference to it
     * has gone.                                                            */
    __weak NSWindow *weak_win = nil;
    @autoreleasepool {
        cdb_window *controller = [[cdb_window alloc] init_with_service:s];
        NSWindow   *win        = controller.window;
        [controller showWindow:nil];

        check([win.title isEqualToString:@CDB_APP_NAME], "chrome: the window is titled");
        check((win.styleMask & NSWindowStyleMaskTitled) != 0 && !win.titlebarAppearsTransparent &&
              (win.styleMask & NSWindowStyleMaskFullSizeContentView) == 0 && win.titleVisibility == NSWindowTitleVisible,
              "chrome: an ordinary title bar, no header bar");
        check(![win isKindOfClass:NSPanel.class], "chrome: a window, not a panel");

        NSView *root = win.contentView;
        NSTextField *health = (NSTextField *)view_with_identifier(root, @"health");
        NSTextField *data   = (NSTextField *)view_with_identifier(root, @"data");
        NSTextField *backup = (NSTextField *)view_with_identifier(root, @"backup-path");
        NSButton    *login  = (NSButton *)view_with_identifier(root, @"login");
        NSTextField *peers  = (NSTextField *)view_with_identifier(root, @"peers");
        NSTextField *left   = (NSTextField *)view_with_identifier(root, @"leftovers");
        check(health && data && backup && login && peers && left, "plate: every line is present");
        check([health.stringValue isEqualToString:@"Checking…"], "plate: the launch check shows as Checking…");
        check(view_with_identifier(root, @"status") == nil, "status: there is no status line");

        CFAbsoluteTime end = CFAbsoluteTimeGetCurrent() + 20.0;
        while (cdb_service_checking(s, cdb_shared) && CFAbsoluteTimeGetCurrent() < end) {
            check_pump(NULL, 0.05);
        }
        [controller refresh];
        check([health.stringValue hasPrefix:@"Healthy — checked "], "plate: the verdict lands as Healthy");
        check([data.stringValue isEqualToString:@"0 notes, 0 tasks, 0 tags"], "plate: the counts of an empty database");
        check([backup.stringValue hasPrefix:@"Backing up to "] &&
              [backup.stringValue containsString:@"alongside the database"] &&
              [backup.stringValue containsString:@"No backup made yet"],
              "backups: the default folder beside the database, with its warning, and no backup yet");
        NSString *db_dir = @(path).stringByDeletingLastPathComponent;
        check([backup.stringValue containsString:db_dir], "backups: the folder named is the sandbox's");
        cdb_service_scan_peers(s, cdb_shared);
        end = CFAbsoluteTimeGetCurrent() + 20.0;
        while (cdb_service_scanning(s, cdb_shared) && CFAbsoluteTimeGetCurrent() < end) {
            check_pump(NULL, 0.05);
        }
        [controller refresh];
        check([peers.stringValue containsString:@"this app"], "connections: this process is listed as this app");
        check(left.isHiddenOrHasHiddenAncestor == (left.stringValue.length == 0),
              "connections: the leftovers line shows only when there is something to say");

        check(all_text_fits(win.contentView), "layout: window-light: no text is cut off");
        check(snapshot(win, dir, @"window-light"), "snapshot: light");
        win.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
        check(snapshot(win, dir, @"window-dark"), "snapshot: dark");
        win.appearance = nil;

        /* The Vault side: nothing chosen, then a file. */
        NSTextField *file   = (NSTextField *)view_with_identifier(root, @"path");
        NSButton    *choose = (NSButton *)view_with_identifier(root, @"vault-choose");
        NSButton    *forget = (NSButton *)view_with_identifier(root, @"vault-forget");
        CGFloat      top    = NSMaxY(win.frame);
        check(choose.hidden && forget.hidden, "vault: its buttons are not on the shared side");
        [controller show_which:cdb_vault];
        check([health.stringValue isEqualToString:@"Not managed"] && !choose.hidden && choose.enabled && forget.hidden,
              "vault: before one is chosen, only Choose Database…");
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
            while (cdb_service_scanning(s, cdb_vault) && CFAbsoluteTimeGetCurrent() < end) {
                check_pump(NULL, 0.05);
            }
            [controller refresh];
            check([health.stringValue hasPrefix:@"Structure intact — checked "] && !forget.hidden,
                  "vault: the verdict claims the structure alone");
            check([data.stringValue hasPrefix:@"KDBX 3.1, AES-256"], "vault: the format");
            check([file.stringValue hasSuffix:@"/Master.kdbx"] && [backup.stringValue containsString:@"/" SHARED_DB_BACKUP_DIR_NAME] &&
                  [backup.stringValue containsString:@"Last backup "], "vault: the file, its folder and its first backup");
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
        }
        [controller show_which:cdb_shared];
        check([data.stringValue hasSuffix:@"tags"] && choose.hidden, "vault: and back to the shared side");

        weak_win = win;
        [win close];
    }
    check_pump(NULL, 0.2);
    check(weak_win == nil, "lifetime: the closed window is released");
    cdb_service_stop(s);
    return check_result();
}
