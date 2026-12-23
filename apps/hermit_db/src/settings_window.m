/*
 * settings_window.m — Settings (see settings_window.h).
 */

#import "settings_window.h"

#import <ServiceManagement/ServiceManagement.h>

#import "shared_look.h"
#import "shared_ui.h"

#include "identity.h"

/*
 * row — views side by side, their text on one line.
 *
 * Inputs:
 *   views — the views
 *   inset — how far in the row starts
 *
 * Output: the stack.
 */
static NSStackView *
row(NSArray<NSView *> *views, CGFloat inset)
{
    NSStackView *stack = [NSStackView stackViewWithViews:views];
    stack.alignment  = NSLayoutAttributeFirstBaseline;
    stack.spacing    = 6;
    stack.edgeInsets = NSEdgeInsetsMake(0, inset, 0, 0);
    return stack;
}

/*
 * login_state — whether the app is registered to start at login
 * (SMAppService; the registration belongs to the bundle that made it).
 *
 * Output: the checkbox's state.
 */
static NSControlStateValue
login_state(void)
{
    return SMAppService.mainAppService.status == SMAppServiceStatusEnabled ? NSControlStateValueOn
                                                                           : NSControlStateValueOff;
}

@interface cdb_settings_window ()
@property (nonatomic, assign) cdb_service *service;
@property (nonatomic, strong) NSButton    *backup_on;
@property (nonatomic, strong) NSTextField *interval;
@property (nonatomic, strong) NSStepper   *interval_step;
@property (nonatomic, strong) NSTextField *keep;
@property (nonatomic, strong) NSStepper   *keep_step;
@property (nonatomic, strong) NSTextField *folder;
@property (nonatomic, strong) NSButton    *choose;
@property (nonatomic, strong) NSTextField *vault_file;
@property (nonatomic, strong) NSButton    *vault_choose;
@property (nonatomic, strong) NSButton    *vault_forget;
@property (nonatomic, strong) NSButton    *login_box;
@end

@implementation cdb_settings_window

/*
 * init_with_service: — see settings_window.h.
 */
- (instancetype)
init_with_service:(cdb_service *)service
{
    if (!(self = [super init])) {
        return nil;
    }
    _service = service;
    [self install_sections:@[
        [[shared_settings_section alloc] init_with_ident:@"backups" label:@"Backups" symbol:@"externaldrive"
                                                  colour:NSColor.systemGreenColor rows:[self backup_rows]],
        [[shared_settings_section alloc] init_with_ident:@"vault" label:@"Vault" symbol:@"lock"
                                                  colour:NSColor.systemOrangeColor rows:[self vault_rows]],
        [[shared_settings_section alloc] init_with_ident:@"general" label:@"General" symbol:@"gearshape"
                                                  colour:NSColor.systemBlueColor rows:[self general_rows]],
    ]];
    [self refresh];
    return self;
}

/*
 * backup_rows — the switch, the schedule, and the folder.
 *
 * Output: the rows.
 */
- (NSArray<NSView *> *)
backup_rows
{
    self.backup_on = [NSButton checkboxWithTitle:@"Back up both databases automatically" target:self
                                          action:@selector(backup_toggled:)];
    self.backup_on.identifier = @"backup-on";

    self.interval      = shared_ui_number_field(self, @selector(number_changed:));
    self.interval_step = shared_ui_stepper(0, SHARED_BACKUP_INTERVAL_MIN_MAX, SHARED_BACKUP_INTERVAL_MIN_STEP,
                                           self, @selector(number_changed:));
    self.interval.identifier = self.interval_step.identifier = @SHARED_SETTING_BACKUP_INTERVAL_MIN;
    self.interval.toolTip    = @"Minutes between backups.  0 backs up only when you choose Back Up Now.";
    self.keep      = shared_ui_number_field(self, @selector(number_changed:));
    self.keep_step = shared_ui_stepper(SHARED_BACKUP_KEEP_MIN, SHARED_BACKUP_KEEP_MAX, 1,
                                       self, @selector(number_changed:));
    self.keep.identifier = self.keep_step.identifier = @SHARED_SETTING_BACKUP_KEEP;
    self.keep.toolTip    = @"How many backups of each database to retain.  The oldest are removed once a NEW "
                            "backup has been verified, never before.";

    self.choose = [NSButton buttonWithTitle:@"Change Folder…" target:self action:@selector(choose_folder:)];
    self.folder = shared_ui_note(@"", shared_settings_text_w() - shared_look_settings_indent);
    self.folder.identifier = @"folder";
    self.folder.selectable = YES;
    return @[
        self.backup_on,
        row(@[[NSTextField labelWithString:@"Every"], self.interval, self.interval_step,
              [NSTextField labelWithString:@"minutes, keeping"], self.keep, self.keep_step,
              [NSTextField labelWithString:@"of each"]], shared_look_settings_indent),
        row(@[self.folder], shared_look_settings_indent),
        row(@[self.choose], shared_look_settings_indent),
        shared_ui_note(@"Every copy is verified, and nothing is copied when nothing has changed.  A folder on a "
                        "disk the databases are not on is safest: one mishap cannot take both.",
                       shared_settings_text_w()),
    ];
}

/*
 * vault_rows — which file the Vault database is, and the buttons that
 * choose another or forget it.
 *
 * Output: the rows.
 */
- (NSArray<NSView *> *)
vault_rows
{
    self.vault_file = shared_ui_note(@"", shared_settings_text_w());
    self.vault_file.identifier = @"vault-file";
    self.vault_file.selectable = YES;
    self.vault_choose = [NSButton buttonWithTitle:@"Choose Database…" target:self action:@selector(choose_vault:)];
    self.vault_choose.identifier = @"vault-choose";
    self.vault_choose.toolTip = @"Say which KeePass file is the Vault database.  It is left where it is.";
    self.vault_forget = [NSButton buttonWithTitle:@"Stop Managing" target:self action:@selector(forget_vault:)];
    self.vault_forget.identifier = @"vault-forget";
    self.vault_forget.toolTip = @"Stop checking and backing this file up.  The file and its backups stay.";
    return @[
        self.vault_file,
        row(@[self.vault_choose, self.vault_forget], 0),
        shared_ui_note(@"Choose the KeePass file (.kdbx) Vault opens to have it checked and backed up.  It is left "
                        "where it is, and no password is needed.", shared_settings_text_w()),
    ];
}

/*
 * general_rows — starting at login.  A daemon that makes the backups is no
 * use when it is not running.
 *
 * Output: the rows.
 */
- (NSArray<NSView *> *)
general_rows
{
    self.login_box = [NSButton checkboxWithTitle:@"Start " @CDB_APP_NAME @" at login" target:self
                                          action:@selector(login_toggled:)];
    self.login_box.identifier = @"login";
    return @[
        self.login_box,
        shared_ui_note(@"Backups and the daily integrity check happen only while it is running.  This adds it to "
                        "the login items (System Settings ▸ General ▸ Login Items).", shared_settings_text_w()),
    ];
}

/*
 * refresh — see settings_window.h.
 */
- (void)
refresh
{
    shared_db *db   = cdb_service_db(self.service);
    BOOL       on   = db != NULL && cdb_policy_value(db, SHARED_SETTING_BACKUP_ENABLED) != 0;
    char      *why  = NULL;          /* why there is no folder              */
    char      *dir  = db != NULL ? shared_db_backup_dir(db, &why) : NULL;
    NSString  *text = dir != NULL ? [NSString stringWithFormat:@"In %s", dir]
                    : db != NULL  ? [NSString stringWithFormat:@"No backup folder: %s", why != NULL ? why : "unknown error"]
                    : @"The shared database, which holds these settings, is closed.";

    self.login_box.state   = login_state();
    self.backup_on.state   = on ? NSControlStateValueOn : NSControlStateValueOff;
    self.backup_on.enabled = db != NULL;
    for (NSControl *c in @[self.interval, self.interval_step, self.keep, self.keep_step, self.choose]) {
        c.enabled = on;
    }
    if (db != NULL) {
        /* One that is being typed into is left alone. */
        if (self.interval.currentEditor == nil) {
            shared_ui_show_number(cdb_policy_value(db, SHARED_SETTING_BACKUP_INTERVAL_MIN),
                                  self.interval, self.interval_step);
        }
        if (self.keep.currentEditor == nil) {
            shared_ui_show_number(cdb_policy_value(db, SHARED_SETTING_BACKUP_KEEP), self.keep, self.keep_step);
        }
    }
    free(dir);
    free(why);

    const char *vault      = cdb_service_path(self.service, cdb_vault);
    NSString   *vault_text = vault != NULL ? @(vault)
                           : cdb_service_checking(self.service, cdb_vault) ? @"Checking\u2026" : @"None chosen yet";
    self.vault_choose.enabled = db != NULL && !cdb_service_busy(self.service, cdb_vault);
    self.vault_forget.enabled = self.vault_choose.enabled && vault != NULL;

    if (![self.folder.stringValue isEqualToString:text] || ![self.vault_file.stringValue isEqualToString:vault_text]) {
        self.folder.stringValue     = text;
        self.vault_file.stringValue = vault_text;
        [self fit];
    }
}

/*
 * section_shown: — a section came into the window: it may have been changed
 * elsewhere meanwhile (System Settings lists the login item too).
 *
 * Inputs:
 *   ident — the section (unused)
 */
- (void)
section_shown:(NSString *)ident
{
    [self refresh];
}

/*
 * store:value: — write one backup-policy integer to shared_settings; a
 * failure is said in a tool panel.
 *
 * Inputs:
 *   key   — SHARED_SETTING_BACKUP_ENABLED, _INTERVAL_MIN or _KEEP
 *   value — the new value
 */
- (void)
store:(const char *)key value:(int64_t)value
{
    char *why = NULL;                /* the module's message                */
    if (cdb_policy_store(cdb_service_db(self.service), key, value, &why) != 0) {
        shared_ui_notice(self.window, @"The backup setting was not saved",
                         [NSString stringWithFormat:@"Could not store %s: %s", key,
                          why != NULL ? why : "unknown error"], nil);
    }
    free(why);
}

/*
 * backup_toggled: — the backup switch.
 *
 * Inputs:
 *   sender — the checkbox
 */
- (void)
backup_toggled:(NSButton *)sender
{
    [self store:SHARED_SETTING_BACKUP_ENABLED value:sender.state == NSControlStateValueOn ? 1 : 0];
    [self refresh];
    cdb_service_changed(self.service);
}

/*
 * number_changed: — the interval or retention field or stepper: the pair
 * agree and the value is stored.  A field left while the database is closed
 * has nowhere to store its value.
 *
 * Inputs:
 *   sender — the field or stepper (identifier = key)
 */
- (void)
number_changed:(NSControl *)sender
{
    BOOL is_interval = [sender.identifier isEqualToString:@SHARED_SETTING_BACKUP_INTERVAL_MIN];

    if (cdb_service_db(self.service) == NULL) {
        return;
    }
    [self store:sender.identifier.UTF8String
          value:shared_ui_show_number(sender.integerValue, is_interval ? self.interval : self.keep,
                                      is_interval ? self.interval_step : self.keep_step)];
    cdb_service_changed(self.service);
}

/*
 * choose_folder: — pick where backups go, starting where they go now, and
 * store it (a refused folder is reported in a tool panel).
 *
 * Inputs:
 *   sender — the button (unused)
 */
- (void)
choose_folder:(id)sender
{
    char     *dir_c = shared_db_backup_dir(cdb_service_db(self.service), NULL);
    NSString *dir   = dir_c != NULL ? @(dir_c) : nil;
    free(dir_c);
    __weak cdb_settings_window *ws = self;
    shared_ui_pick_path(SharedPickFolder, @"Choose Backup Folder", @"Select", nil, dir, nil, ^(NSString *path) {
        cdb_settings_window *s = ws;
        if (path == nil || s == nil || cdb_service_db(s.service) == NULL) {
            return;
        }
        char *why = NULL;            /* the module's reason for refusing it */
        if (shared_db_set_backup_dir(cdb_service_db(s.service), path.fileSystemRepresentation, &why) != 0) {
            shared_ui_notice(s.window, @"That folder cannot be used", why != NULL ? @(why) : @"Unknown error.", nil);
            free(why);
        }
        [s refresh];
        cdb_service_changed(s.service);
    });
}

/*
 * choose_vault: — Choose Database…: pick the KeePass file, starting in the
 * folder of the one Vault opened last, and have the service take it on.
 *
 * Inputs:
 *   sender — the button (unused)
 */
- (void)
choose_vault:(id)sender
{
    const char *now  = cdb_service_path(self.service, cdb_vault);
    NSString   *file = now != NULL ? @(now) : nil;
    if (file == nil) {
        NSString *last = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("LastDatabasePath"),
                                                                     CFSTR(CDB_VAULT_BUNDLE_ID)));
        file = [last isKindOfClass:NSString.class] ? [NSURL URLWithString:last].path : nil;
    }
    __weak cdb_settings_window *ws = self;
    shared_ui_pick_path(SharedPickOpenFile, @"Choose the KeePass file (.kdbx) Vault opens", @"Choose", nil,
                        file.stringByDeletingLastPathComponent, nil, ^(NSString *path) {
        cdb_settings_window *s = ws;
        if (path != nil && s != nil) {
            cdb_service_set_vault(s.service, path.fileSystemRepresentation);
        }
    });
}

/*
 * forget_vault: — Stop Managing, after asking.
 *
 * Inputs:
 *   sender — the button (unused)
 */
- (void)
forget_vault:(id)sender
{
    __weak cdb_settings_window *ws = self;
    shared_ui_confirm(self.window, @"Stop managing the Vault database?",
                      @"It is no longer checked or backed up.  The file and the backups made so far stay "
                       "where they are.", @"Stop Managing", NO, ^(BOOL confirmed) {
        cdb_settings_window *s = ws;
        if (confirmed && s != nil) {
            cdb_service_set_vault(s.service, NULL);
        }
    });
}

/*
 * login_toggled: — register or unregister the app as a login item.  A
 * refusal (macOS asks the user to allow it under System Settings the
 * first time, or the bundle moved) is shown and the box put back.
 *
 * Inputs:
 *   sender — the checkbox
 */
- (void)
login_toggled:(NSButton *)sender
{
    NSError *error = nil;
    BOOL     on    = sender.state == NSControlStateValueOn;
    BOOL     ok    = on ? [SMAppService.mainAppService registerAndReturnError:&error]
                        : [SMAppService.mainAppService unregisterAndReturnError:&error];
    if (!ok) {
        shared_ui_notice(self.window, on ? @"Could not add the login item" : @"Could not remove the login item",
                         error.localizedDescription, nil);
    }
    sender.state = login_state();
}

@end
