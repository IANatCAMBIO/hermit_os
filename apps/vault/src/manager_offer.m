/*
 * manager_offer — see manager_offer.h.
 */

#import "manager_offer.h"
#import "vault_ui.h"
#import "vault_proof.h"

#ifndef MANAGER_BUNDLE_ID
#error "MANAGER_BUNDLE_ID (Hermit OS Database Manager's bundle identifier) is set by the Makefile"
#endif

/*
 * resolved — a path with its links followed, to compare files by.
 *
 * Inputs:
 *   path — the path
 *
 * Output: the resolved path, or the path itself when it does not resolve.
 */
static NSString *
resolved(NSString *path)
{
    char real[PATH_MAX];
    return realpath(path.fileSystemRepresentation, real) != NULL ? @(real) : path;
}

/*
 * manager_app — where the manager is: the running copy, else the installed
 * one.
 *
 * Output: the app, or nil when there is none.
 */
static NSURL *
manager_app(void)
{
    NSRunningApplication *running =
        [NSRunningApplication runningApplicationsWithBundleIdentifier:@MANAGER_BUNDLE_ID].firstObject;
    return running.bundleURL ?: [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:@MANAGER_BUNDLE_ID];
}

NSURL *
manager_offer_folder(void)
{
    char  *path   = shared_db_path(NULL);
    NSURL *folder = path != NULL ? [NSURL fileURLWithPath:@(path)].URLByDeletingLastPathComponent : nil;
    free(path);
    return folder;
}

NSString *
manager_offer_managed(void)
{
    shared_db *db   = vault_proof_open();
    char      *path = NULL;
    if (db == NULL) {
        return nil;
    }
    shared_settings_get(db, SHARED_SETTING_VAULT_PATH, &path, NULL);
    shared_db_close(db);
    NSString *managed = path != NULL ? @(path) : nil;
    free(path);
    return managed;
}

NSAlert *
manager_offer_question(NSURL *url, NSString *managed)
{
    if (managed != nil && [resolved(managed) isEqualToString:resolved(url.path)]) {
        return nil;
    }
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = [NSString stringWithFormat:
        VAULT_UI_STRING(@"Localizable", @"manager_offer.title",
                        @"Have Hermit OS Database Manager monitor “%@”?"), url.lastPathComponent];
    NSString *message = VAULT_UI_STRING(@"Localizable", @"manager_offer.message",
        @"It checks the file for damage and backs it up on its schedule, without ever needing your master password.");
    if (managed != nil) {
        NSString *replaces = [NSString stringWithFormat:
            VAULT_UI_STRING(@"Localizable", @"manager_offer.replaces",
                @"It monitors one Vault database at a time, now “%@”. That one would no longer be checked or backed "
                 "up; the file and its backups stay where they are."), managed.stringByAbbreviatingWithTildeInPath];
        message = [NSString stringWithFormat:@"%@\n\n%@", message, replaces];
    }
    alert.informativeText = message;
    NSButton *yes = [alert addButtonWithTitle:VAULT_UI_STRING(@"Localizable", @"manager_offer.yes", @"Monitor")];
    NSButton *no  = [alert addButtonWithTitle:VAULT_UI_STRING(@"Localizable", @"manager_offer.no", @"Don’t Monitor")];
    if (managed != nil) {
        yes.keyEquivalent = @"";
        no.keyEquivalent  = @"\r";
    }
    return alert;
}

void
manager_offer_file(NSURL *url)
{
    NSURL   *app   = manager_app();
    NSAlert *alert = app != nil ? manager_offer_question(url, manager_offer_managed()) : nil;
    if (alert == nil || [alert runModal] != NSAlertFirstButtonReturn) {
        return;
    }
    NSWorkspaceOpenConfiguration *how = [NSWorkspaceOpenConfiguration configuration];
    how.activates         = NO;
    how.addsToRecentItems = NO;
    [NSWorkspace.sharedWorkspace openURLs:@[url] withApplicationAtURL:app configuration:how
                        completionHandler:^(NSRunningApplication *running, NSError *error) {
        if (error != nil) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [[NSAlert alertWithError:error] runModal];
            });
        }
    }];
}
