/*
 * gui.m — AppCleaner.app: a drop-target / list front end for deleting apps.
 *
 * Two modes, switched from View > List Mode:
 *   dropzone — a 200x200 window; drop one or more .app bundles on it.
 *   list     — a resizable window listing the apps in ~/Applications and
 *              /Applications, each row with a trash button.
 * Either way the same review panel appears before anything is moved to the
 * Trash; ticking its "Leave a stub .app" puts an inert placeholder where each
 * deleted app was (stub.h), so management software does not reinstall it.
 *
 * AppCleaner > Scan for Orphan Files drives the same panel from the other
 * end: instead of the files one app owns, it finds the files no installed app
 * owns at all — what uninstalling an app by dragging it to the Trash leaves
 * behind — grouped under the app each is attributed to.
 */

#import <Cocoa/Cocoa.h>

#include "apps.h"
#include "orphan.h"
#include "scan.h"
#include "stub.h"
#include "util.h"

#define AC_DROPZONE_SIDE   200.0
#define AC_LIST_WIDTH      360.0
#define AC_LIST_HEIGHT     480.0
#define AC_LIST_MIN_WIDTH  280.0
#define AC_LIST_MIN_HEIGHT 200.0
#define AC_ROW_HEIGHT      52.0
#define AC_ICON_SIDE       36.0
#define AC_ABOUT_ICON_SIDE 128.0
#define AC_INLINE_NAMES    6
#define AC_CONFIRM_WIDTH     720.0  /* the review panel's first width, in points */
#define AC_CONFIRM_MIN_WIDTH 420.0
#define AC_CONFIRM_LIST_HEIGHT 260.0 /* the file list's share of the panel when deleting an app */
#define AC_ORPHAN_WIDTH        860.0 /* the orphan-files panel is wider: more paths, longer paths */
#define AC_ORPHAN_LIST_HEIGHT  520.0
#define AC_ORPHAN_ICON_SIDE    64.0
#define AC_ORPHAN_MIN_APPS     10   /* fewer installed apps than this means the app list failed; see scan_orphans: */
#define AC_NOTE_INSET          102.0 /* lines a note up under the path column of AcEntryCell */
#define AC_AI_MAX_GROUPS       250  /* a bound on one request, not a feature; the largest first */
#define AC_AI_MAX_PATHS        5    /* paths per group in the prompt */
#define AC_AI_BATCH            25   /* groups per request; see review_with_claude: */
#define AC_AI_ROUNDS           4    /* tries per batch when the sign-in reads as absent */
#define AC_AI_ROUND_PAUSE      8.0  /* seconds between those tries */
#define AC_AI_TIMEOUT          600.0
#define AC_PROGRESS_WIDTH      460.0
#define AC_PROGRESS_INTERVAL   0.1  /* seconds between progress labels; see report: */
#define AC_DEFAULT_SENSITIVITY SCAN_SENSITIVITY_ENHANCED /* used until the user picks one in the View menu */

static NSString *const ac_list_mode_key   = @"list_mode";
static NSString *const ac_sensitivity_key = @"sensitivity";
static NSString *const ac_confirm_width_key = @"confirm_width";
static NSString *const ac_orphan_width_key  = @"orphan_width";
static NSString *const ac_leave_stub_key    = @"leave_stub"; /* the review panel's last "Leave a stub .app" */

/* The View > Match Sensitivity choices; a menu item's tag is its SCAN_SENSITIVITY_* value. */
static const struct {
    int level;
    NSString *title;
} ac_sensitivities[] = {
    { SCAN_SENSITIVITY_STRICT, @"Strict \u2014 exact names" },
    { SCAN_SENSITIVITY_ENHANCED, @"Enhanced \u2014 partial names" },
    { SCAN_SENSITIVITY_DEEP, @"Deep \u2014 also company and team ID (slower)" },
};

/* The About panel: a quote, then links (the apps are camb.io's, BSD licensed). */
static NSString *const ac_about_quote       = @"\u201cDoes this spark joy?\u201d \u2014 Marie Kondo";
static NSString *const ac_about_site_url    = @"https://camb.io";
static NSString *const ac_about_license_url = @"https://opensource.org/license/bsd-3-clause";
static NSString *const ac_build_date_key    = @"AppCleanerBuildDate";

/*
 * ac_is_candidate_app — decide whether a path may be listed or deleted.
 *
 * Inputs:
 *   path — filesystem path, must not be nil
 * Output:
 *   YES if path is a directory named *.app that is neither one of Apple's
 *   apps nor this program's own bundle, NO otherwise.
 */
static BOOL
ac_is_candidate_app(NSString *path)
{
    BOOL is_dir = NO;

    if ([path.pathExtension caseInsensitiveCompare:@"app"] != NSOrderedSame) {
        return NO;
    }
    if ([path isEqualToString:NSBundle.mainBundle.bundlePath]) {
        return NO;
    }
    if (![[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&is_dir] || !is_dir) {
        return NO;
    }
    return ![[NSBundle bundleWithPath:path].bundleIdentifier hasPrefix:@"com.apple."];
}

/*
 * ac_app_display_name — the name Finder shows for an app, without ".app".
 *
 * Inputs:
 *   path — path of an app bundle
 * Output:
 *   display name string.
 */
static NSString *
ac_app_display_name(NSString *path)
{
    NSString *name = [[NSFileManager defaultManager] displayNameAtPath:path];

    if ([name.pathExtension caseInsensitiveCompare:@"app"] == NSOrderedSame) {
        name = name.stringByDeletingPathExtension;
    }
    return name;
}

/*
 * ac_show_about — the standard About panel: the quote, "camb.io · BSD
 * License" as links (centred), the app icon, and "Built <date>" from the
 * bundle's build stamp as the version line. Mirrors shared_ui_show_about()
 * in the DesktopOS apps.
 */
static void
ac_show_about(void)
{
    NSMutableParagraphStyle *centred = [NSMutableParagraphStyle new];
    NSDictionary *plain;
    NSArray<NSArray<NSString *> *> *links = @[
        @[ @"camb.io", ac_about_site_url ],
        @[ @"BSD License", ac_about_license_url ],
    ];
    NSMutableAttributedString *credits;
    NSMutableDictionary *options = [NSMutableDictionary dictionary];
    NSString *stamp = NSBundle.mainBundle.infoDictionary[ac_build_date_key];
    NSDate *built = stamp ? [[NSISO8601DateFormatter new] dateFromString:stamp] : nil;
    NSImage *source = [[NSImage alloc] initWithContentsOfFile:[NSBundle.mainBundle pathForResource:@"AppCleaner"
                                                                                              ofType:@"icns"]];

    centred.alignment = NSTextAlignmentCenter;
    plain = @{
        NSFontAttributeName : [NSFont systemFontOfSize:NSFont.systemFontSize],
        NSForegroundColorAttributeName : NSColor.labelColor,
        NSParagraphStyleAttributeName : centred,
    };
    credits = [[NSMutableAttributedString alloc] initWithString:[ac_about_quote stringByAppendingString:@"\n\n"]
                                                     attributes:plain];
    for (NSArray<NSString *> *link in links) {
        NSMutableDictionary *attrs = [plain mutableCopy];

        if (link != links.firstObject) {
            [credits appendAttributedString:[[NSAttributedString alloc] initWithString:@"  \u00b7  "
                                                                            attributes:plain]];
        }
        attrs[NSLinkAttributeName] = [NSURL URLWithString:link[1]];
        [credits appendAttributedString:[[NSAttributedString alloc] initWithString:link[0] attributes:attrs]];
    }
    options[NSAboutPanelOptionCredits] = credits;

    /* The artwork itself (NSApp.applicationIconImage already carries macOS's
     * grey backdrop), drawn at its final size. */
    if (source != nil) {
        options[NSAboutPanelOptionApplicationIcon] =
        [NSImage imageWithSize:NSMakeSize(AC_ABOUT_ICON_SIDE, AC_ABOUT_ICON_SIDE)
                       flipped:NO
                drawingHandler:^BOOL(NSRect rect) {
                    [source drawInRect:rect];
                    return YES;
                }];
    }
    if (built != nil) {
        options[NSAboutPanelOptionVersion] = @"";
        options[NSAboutPanelOptionApplicationVersion] =
            [@"Built " stringByAppendingString:[NSDateFormatter localizedStringFromDate:built
                                                                              dateStyle:NSDateFormatterMediumStyle
                                                                              timeStyle:NSDateFormatterShortStyle]];
    }
    [NSApp orderFrontStandardAboutPanelWithOptions:options];
}

/* ------------------------------------------------------------------ */

@interface AcAppItem : NSObject
@property (copy) NSString *path;
@property (copy) NSString *name;
@property (copy) NSString *bundle_id;
@property (strong) NSImage *icon;
@end

@implementation AcAppItem
@end

/*
 * ac_scan_applications — list user-visible apps in ~/Applications and
 * /Applications, descending into subfolders but not into the apps themselves
 * (Apple's com.apple.* apps and this program are left out).  Stubs stay in:
 * their stone-block icon tells them apart, and the list is how one is deleted.
 *
 * Output:
 *   array of AcAppItem sorted by name. Touches the filesystem, so call it
 *   off the main thread.
 */
static NSArray<AcAppItem *> *
ac_scan_applications(void)
{
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *dirs = @[
        [NSHomeDirectory() stringByAppendingPathComponent:@"Applications"],
        @"/Applications",
    ];
    NSMutableArray<AcAppItem *> *items = [NSMutableArray array];

    for (NSString *dir in dirs) {
        NSDirectoryEnumerator<NSString *> *walk = [fm enumeratorAtPath:dir];

        for (NSString *file in walk) {
            NSString *path = [dir stringByAppendingPathComponent:file];
            AcAppItem *item;

            if ([file.pathExtension caseInsensitiveCompare:@"app"] == NSOrderedSame) {
                [walk skipDescendants];
            }
            if (!ac_is_candidate_app(path)) {
                continue;
            }
            item = [AcAppItem new];
            item.path = path;
            item.name = ac_app_display_name(path);
            item.bundle_id = [NSBundle bundleWithPath:path].bundleIdentifier;
            item.icon = [[NSWorkspace sharedWorkspace] iconForFile:path];
            item.icon.size = NSMakeSize(AC_ICON_SIDE, AC_ICON_SIDE);
            [items addObject:item];
        }
    }

    [items sortUsingComparator:^NSComparisonResult(AcAppItem *a, AcAppItem *b) {
        return [a.name localizedCaseInsensitiveCompare:b.name];
    }];
    return items;
}

@interface AcEntry : NSObject
@property (copy) NSString *path;
@property int64_t size;
@property BOOL selected; /* ticked in the confirmation panel; only these are deleted */
@end

@implementation AcEntry
@end

@interface AcPlan : NSObject
@property (copy) NSString *name;
@property (copy) NSString *note;                       /* what Claude made of the group; may be nil */
@property (copy) NSString *detail;                     /* shown beside the heading; may be nil */
@property (strong) NSMutableArray<AcEntry *> *entries; /* bundle first, then auxiliary files */
@property (copy) NSString *bundle_path;                /* the app deleted; nil for orphan groups */
@property stub_identity_t stub_identity;               /* a stub's names, read while the app is there */
@end

@implementation AcPlan
@end

/*
 * ac_build_plan — work out everything that deleting one app would remove:
 * the bundle plus the auxiliary files scan_leftovers() matches to it.
 *
 * Inputs:
 *   path        — app bundle path
 *   installed   — the apps on this Mac (ac_installed_inventory), whose files
 *                 are left out; may be NULL
 *   count       — number of entries in installed
 *   sensitivity — SCAN_SENSITIVITY_{STRICT,ENHANCED,DEEP}
 * Output:
 *   plan with the bundle as entry 0, sizes filled in, ticked but for the
 *   files that may be another app's (leftover_t's sure). Walks the disk, so
 *   call it off the main thread.
 */
static AcPlan *
ac_build_plan(NSString *path, const app_info_t *installed, int count, int sensitivity)
{
    AcPlan *plan = [AcPlan new];
    AcEntry *bundle = [AcEntry new];
    app_info_t info;
    leftover_list_t *left;

    memset(&info, 0, sizeof(info));
    snprintf(info.path, sizeof(info.path), "%s", path.fileSystemRepresentation);
    snprintf(info.name, sizeof(info.name), "%s", ac_app_display_name(path).UTF8String);
    snprintf(info.bundle_id, sizeof(info.bundle_id), "%s",
             [NSBundle bundleWithPath:path].bundleIdentifier.UTF8String ?: "");
    info.bundle_size = dir_size(info.path);

    stub_identity_t identity;

    stub_identity_read(info.path, &identity);
    plan.stub_identity = identity;
    plan.bundle_path = path;
    plan.name = path.lastPathComponent;
    plan.entries = [NSMutableArray array];
    bundle.path = path;
    bundle.size = info.bundle_size;
    bundle.selected = YES;
    [plan.entries addObject:bundle];

    left = scan_leftovers(&info, installed, count, sensitivity);
    for (int i = 0; left != NULL && i < left->count; i++) {
        AcEntry *entry = [AcEntry new];

        entry.path = [NSString stringWithUTF8String:left->items[i].path];
        entry.size = left->items[i].size;
        entry.selected = left->items[i].sure != 0;
        [plan.entries addObject:entry];
    }
    scan_free(left);
    return plan;
}

/*
 * ac_size_string — format a byte count the way the CLI does ("1.4 GB").
 *
 * Inputs:
 *   bytes — size in bytes
 * Output:
 *   formatted string.
 */
static NSString *
ac_size_string(int64_t bytes)
{
    char buf[32];

    format_bytes(bytes, buf, sizeof(buf));
    return [NSString stringWithUTF8String:buf];
}

@interface AcEntryCell : NSTableCellView
@property (strong, readonly) NSButton *check;
@property (strong, readonly) NSTextField *size_field;
@end

@implementation AcEntryCell

/*
 * init — build one file row: a checkbox, the size (right-aligned), and the
 * full path, shortened in the middle when it does not fit.
 *
 * Output:
 *   the initialized cell.
 */
- (instancetype)
init
{
    self = [super initWithFrame:NSZeroRect];
    if (self == nil) {
        return nil;
    }

    _check = [NSButton checkboxWithTitle:@"" target:nil action:nil];
    _size_field = [NSTextField labelWithString:@""];
    _size_field.font = [NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightRegular];
    _size_field.alignment = NSTextAlignmentRight;
    NSTextField *path = [NSTextField labelWithString:@""];
    path.font = [NSFont systemFontOfSize:11];
    path.lineBreakMode = NSLineBreakByTruncatingMiddle;
    [path setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                   forOrientation:NSLayoutConstraintOrientationHorizontal];

    for (NSView *view in @[ _check, _size_field, path ]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:view];
    }
    self.textField = path;
    [NSLayoutConstraint activateConstraints:@[
        [_check.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:6],
        [_check.widthAnchor constraintEqualToConstant:18],
        [_check.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_size_field.leadingAnchor constraintEqualToAnchor:_check.trailingAnchor constant:4],
        [_size_field.widthAnchor constraintEqualToConstant:64],
        [_size_field.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [path.leadingAnchor constraintEqualToAnchor:_size_field.trailingAnchor constant:10],
        [path.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-6],
        [path.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
    ]];
    return self;
}

@end

/*
 * ac_note — a row holding what Claude made of the group above it.  A class of
 * its own rather than a bare string, so the table can tell a note row from the
 * plans and entries that share the array.
 */
@interface ac_note : NSObject
@property (copy) NSString *text;
@end

@implementation ac_note
@end

/*
 * ac_note_font — the font notes are set in, small and the same everywhere so
 * that measuring a note and drawing it cannot disagree.
 *
 * Output:
 *   the shared font.
 */
static NSFont *
ac_note_font(void)
{
    return [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
}

/*
 * ac_note_cell — a note row: Claude's reading of the group, set small and
 * indented to start under the file paths above it.
 */
@interface ac_note_cell : NSTableCellView
@end

@implementation ac_note_cell

/*
 * init — build the wrapping note label.
 *
 * Output:
 *   the initialized cell.
 */
- (instancetype)
init
{
    self = [super initWithFrame:NSZeroRect];
    if (self == nil) {
        return nil;
    }

    NSTextField *note = [NSTextField wrappingLabelWithString:@""];

    note.font = ac_note_font();
    note.textColor = NSColor.secondaryLabelColor;
    note.translatesAutoresizingMaskIntoConstraints = NO;
    [note setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                   forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self addSubview:note];
    self.textField = note;
    [NSLayoutConstraint activateConstraints:@[
        [note.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:AC_NOTE_INSET],
        [note.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-6],
        [note.topAnchor constraintEqualToAnchor:self.topAnchor constant:2],
        [note.bottomAnchor constraintLessThanOrEqualToAnchor:self.bottomAnchor constant:-2],
    ]];
    return self;
}

@end

/*
 * ac_group_cell — an app's heading row in the review panel: a checkbox
 * covering the whole group, the app's name, and what the group amounts to.
 * The checkbox lines up with the file rows' own, so a column of them reads as
 * one list.
 */
@interface ac_group_cell : NSTableCellView
@property (strong, readonly) NSButton *check;
@property (strong, readonly) NSTextField *detail_field;
@end

@implementation ac_group_cell

/*
 * init — build the heading row.
 *
 * Output:
 *   the initialized cell.
 */
- (instancetype)
init
{
    self = [super initWithFrame:NSZeroRect];
    if (self == nil) {
        return nil;
    }

    _check = [NSButton checkboxWithTitle:@"" target:nil action:nil];
    /* Part-ticked groups need a third state to show, but not to be clicked
     * into: group_toggled: always moves to all or nothing. */
    _check.allowsMixedState = YES;
    _check.toolTip = @"Tick or clear every file in this group";
    NSTextField *heading = [NSTextField labelWithString:@""];
    heading.font = [NSFont boldSystemFontOfSize:12];
    heading.lineBreakMode = NSLineBreakByTruncatingTail;
    _detail_field = [NSTextField labelWithString:@""];
    _detail_field.font = [NSFont systemFontOfSize:11];
    _detail_field.textColor = NSColor.secondaryLabelColor;
    _detail_field.alignment = NSTextAlignmentRight;

    for (NSView *view in @[ _check, heading, _detail_field ]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:view];
    }
    self.textField = heading;
    [heading setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                      forOrientation:NSLayoutConstraintOrientationHorizontal];
    [NSLayoutConstraint activateConstraints:@[
        [_check.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:6],
        [_check.widthAnchor constraintEqualToConstant:18],
        [_check.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [heading.leadingAnchor constraintEqualToAnchor:_check.trailingAnchor constant:4],
        [heading.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_detail_field.leadingAnchor constraintGreaterThanOrEqualToAnchor:heading.trailingAnchor constant:8],
        [_detail_field.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-6],
        [_detail_field.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
    ]];
    return self;
}

@end

/*
 * AcBannerView — a rounded, yellow-tinted warning strip. Its height comes
 * from the views placed inside it with Auto Layout.
 */
@interface AcBannerView : NSView
@end

@implementation AcBannerView

/*
 * drawRect: — fill and outline the rounded rectangle in the system yellow
 * (drawn here so the colors follow light/dark appearance).
 *
 * Inputs:
 *   dirty — region needing redraw (unused)
 */
- (void)
drawRect:(NSRect)dirty
{
    NSBezierPath *shape = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 0.5, 0.5)
                                                          xRadius:6
                                                          yRadius:6];

    (void)dirty;
    [[NSColor.systemYellowColor colorWithAlphaComponent:0.25] setFill];
    [shape fill];
    [NSColor.systemYellowColor setStroke];
    [shape stroke];
}

@end

static void ac_show_message(NSAlertStyle style, NSString *message, NSString *detail);
static NSString *ac_shell_quote(NSString *text);
static NSString *ac_shell_arguments(NSArray<NSString *> *words);

/*
 * ac_scan_monitor — the Cancel button and the progress line of the orphan
 * scan.  The scan runs in the background and calls report: for every
 * candidate it considers, so this is the one object both threads touch:
 * cancelled is written on the main thread and read on the scan's.
 */
@interface ac_scan_monitor : NSObject
@property BOOL cancelled;
@property (weak) NSTextField *status;
@end

@implementation ac_scan_monitor {
    CFAbsoluteTime _shown; /* when the progress line was last updated */
}

/*
 * report: — show how far the scan has reached, and say whether to carry on.
 *
 * Called on the scan's queue, thousands of times: a dispatch to the main
 * queue per directory entry would swamp it and leave the scan waiting on the
 * interface, so the line is only redrawn a few times a second.
 *
 * Inputs:
 *   where — path the scan has reached, in filesystem representation
 * Output:
 *   YES to carry on, NO once Cancel has been pressed.
 */
- (BOOL)
report:(const char *)where
{
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();

    if (now - _shown >= AC_PROGRESS_INTERVAL) {
        NSString *path = [[NSFileManager defaultManager] stringWithFileSystemRepresentation:where
                                                                                    length:strlen(where)];

        _shown = now;
        path = path.stringByAbbreviatingWithTildeInPath ?: @"";
        dispatch_async(dispatch_get_main_queue(), ^{
            self.status.stringValue = path;
        });
    }
    return !self.cancelled;
}

/*
 * cancel: — the sheet's Cancel button: stop the scan at its next candidate.
 *
 * Inputs:
 *   sender — the button (unused)
 */
- (void)
cancel:(id)sender
{
    (void)sender;
    self.cancelled = YES;
    self.status.stringValue = @"Stopping\u2026";
}

@end

/*
 * ac_scan_progress — orphan_scan's progress callback, bridged to the monitor.
 *
 * Inputs:
 *   where — path the scan has reached
 *   ctx   — the ac_scan_monitor
 * Output:
 *   1 to carry on, 0 to stop.
 */
static int
ac_scan_progress(const char *where, void *ctx)
{
    return [(__bridge ac_scan_monitor *)ctx report:where] ? 1 : 0;
}

/*
 * ac_subprocess_environment — this process's environment with Claude Code's
 * own session variables taken out.
 *
 * AppCleaner may itself have been started from inside a Claude Code session —
 * from a terminal running one, or by that session — in which case it inherits
 * CLAUDECODE, CLAUDE_CODE_SESSION_ID, the messaging socket and the rest. A
 * claude launched with those set takes itself for a nested child of that
 * session and will not use the signed-in account: it answers "Not logged in"
 * however well signed in the user is. Clearing them makes the subprocess an
 * ordinary top-level run whatever launched AppCleaner.
 *
 * An ANTHROPIC_* variable that is set but empty goes too, for the reason
 * given at that test. One with a value is the user's own API configuration
 * and is passed through untouched.
 *
 * Output:
 *   the environment to give a subprocess.
 */
static NSDictionary<NSString *, NSString *> *
ac_subprocess_environment(void)
{
    NSMutableDictionary<NSString *, NSString *> *environment =
        [NSProcessInfo.processInfo.environment mutableCopy];

    BOOL stripped = NO;

    for (NSString *name in environment.allKeys) {
        if ([name isEqualToString:@"CLAUDECODE"] || [name isEqualToString:@"CLAUDE_PID"] ||
            [name hasPrefix:@"CLAUDE_CODE_"]) {
            [environment removeObjectForKey:name];
            stripped = YES;
            continue;
        }
        /*
         * An ANTHROPIC_* variable set to nothing is worse than absent. Claude
         * Code takes the presence of ANTHROPIC_API_KEY or ANTHROPIC_AUTH_TOKEN
         * as "use an API key", stops consulting the keychain, then finds no
         * key to use and reports "Not logged in" with authMethod "none" --
         * measured, not guessed: an empty value reproduces that exactly,
         * while a wrong-but-present key reports "api_key" instead. An empty
         * value cannot be a usable setting for any of them, so it goes.
         */
        if ([name hasPrefix:@"ANTHROPIC_"] &&
            [environment[name] stringByTrimmingCharactersInSet:
                NSCharacterSet.whitespaceAndNewlineCharacterSet].length == 0) {
            [environment removeObjectForKey:name];
            stripped = YES;
        }
    }
    /*
     * With nothing to take out, nothing is put in: nil leaves the subprocess
     * to inherit the environment as it stands. Handing NSTask a dictionary
     * replaces the environment wholesale with this process's idea of it,
     * which is not always the whole of what a child would otherwise have
     * had — not a difference worth risking when there is nothing to strip.
     */
    return stripped ? environment : nil;
}

/*
 * ac_run_task — run a program, feed it input, and collect what it prints.
 *
 * Inputs:
 *   launch_path — the executable
 *   args        — its arguments
 *   input       — written to its standard input, which is then closed; may be nil
 *   timeout     — seconds before the program is killed
 *   should_stop — polled while it runs; return YES to kill it early. May be nil
 *   errors      — set to whatever it wrote to standard error; may be NULL
 *   timed_out   — set to YES if the timeout killed it; may be NULL
 *   status      — set to its exit status, or -1 if it was killed or could not
 *                 be started; may be NULL
 * Output:
 *   its standard output, or nil if it could not be started. Blocks until the
 *   program exits, so call it off the main thread.
 */
static NSString *
ac_run_task(NSString *launch_path, NSArray<NSString *> *args, NSString *input,
            NSTimeInterval timeout, BOOL (^should_stop)(void), NSString **errors, BOOL *timed_out,
            int *status)
{
    NSTask *task = [NSTask new];
    NSPipe *output = [NSPipe pipe];
    NSPipe *problems = [NSPipe pipe];
    NSPipe *feed = [NSPipe pipe];
    NSError *error = nil;
    dispatch_group_t collecting = dispatch_group_create();
    __block NSData *problem_data = nil;
    __block BOOL killed = NO;
    NSData *data;

    task.executableURL = [NSURL fileURLWithPath:launch_path];
    task.arguments = args;
    NSDictionary<NSString *, NSString *> *environment = ac_subprocess_environment();

    if (environment != nil) {
        task.environment = environment;
    }
    task.standardOutput = output;
    task.standardError = problems;
    task.standardInput = feed;
    if (![task launchAndReturnError:&error]) {
        if (errors != NULL) {
            *errors = error.localizedDescription;
        }
        if (status != NULL) {
            *status = -1;
        }
        return nil;
    }
    /*
     * Standard error is drained on its own queue: left unread it fills its
     * pipe and stops the program, which would look like a hang.
     */
    dispatch_group_async(collecting, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        problem_data = [problems.fileHandleForReading readDataToEndOfFile];
    });
    /*
     * A watchdog on its own queue, so neither a program that never answers nor
     * one the user has stopped waiting for can hold everything open. It is a
     * poll rather than a single timer because Cancel has to take effect while
     * the program is still running, not once it finishes.
     */
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:timeout];

        while (task.isRunning) {
            if (deadline.timeIntervalSinceNow <= 0) {
                killed = YES;
                [task terminate];
                return;
            }
            if (should_stop != nil && should_stop()) {
                [task terminate];
                return;
            }
            [NSThread sleepForTimeInterval:0.25];
        }
    });
    /*
     * The input goes out on its own queue. A pipe holds only so much, so a
     * prompt bigger than that would block here until the program drained it,
     * while the program could be blocked writing output nobody is reading
     * yet — a deadlock that only shows up once the prompt grows.
     */
    dispatch_group_async(collecting, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        @try {
            if (input != nil) {
                [feed.fileHandleForWriting writeData:[input dataUsingEncoding:NSUTF8StringEncoding]];
            }
            [feed.fileHandleForWriting closeFile];
        } @catch (NSException *broken_pipe) {
            (void)broken_pipe;
        }
    });
    data = [output.fileHandleForReading readDataToEndOfFile];
    dispatch_group_wait(collecting, DISPATCH_TIME_FOREVER);
    [task waitUntilExit];

    if (errors != NULL) {
        *errors = [[[NSString alloc] initWithData:problem_data ?: [NSData data]
                                         encoding:NSUTF8StringEncoding]
                      stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    }
    if (timed_out != NULL) {
        *timed_out = killed;
    }
    if (status != NULL) {
        *status = killed ? -1 : task.terminationStatus;
    }
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

/*
 * ac_claude_path — find the Claude Code command.
 *
 * A launched .app inherits only /usr/bin:/bin:/usr/sbin:/sbin, and Claude Code
 * installs itself outside all four, so the usual places are tried first and
 * the user's login shell asked only if none of them has it.
 *
 * Output:
 *   path to the executable, or nil if it is not installed.
 */
static NSString *
ac_claude_path(void)
{
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *candidates = @[
        @"~/.claude/local/claude", @"~/.local/bin/claude", @"/opt/homebrew/bin/claude",
        @"/usr/local/bin/claude", @"~/.bun/bin/claude", @"/opt/local/bin/claude",
    ];
    NSString *shell = NSProcessInfo.processInfo.environment[@"SHELL"] ?: @"/bin/sh";
    NSString *found;

    for (NSString *candidate in candidates) {
        NSString *path = candidate.stringByExpandingTildeInPath;

        if ([fm isExecutableFileAtPath:path]) {
            return path;
        }
    }
    /* A login shell knows about version managers, which put it anywhere. */
    found = [ac_run_task(shell, @[ @"-lc", @"command -v claude" ], nil, 20.0, nil, NULL, NULL, NULL)
                stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    found = [found componentsSeparatedByString:@"\n"].firstObject;
    return found.length > 0 && [fm isExecutableFileAtPath:found] ? found : nil;
}

/*
 * ac_ai_prompt — the question put to Claude about a scan's findings.
 *
 * Inputs:
 *   plans — every group on show, largest first
 *   range — the groups to ask about, numbered in the prompt by their position
 *           in plans so the answer maps straight back
 * Output:
 *   the prompt. At most AC_AI_MAX_PATHS paths of each group are listed, which
 *   is enough to recognise a group without making the request enormous.
 */
static NSString *
ac_ai_prompt(NSArray<AcPlan *> *plans, NSRange range)
{
    NSMutableString *prompt = [NSMutableString string];

    [prompt appendString:
        @"You are checking the findings of a macOS cleanup tool. It has guessed that each numbered "
         "group of files below was left behind by an application that is no longer installed, and "
         "it guesses from filenames alone, so some of its findings are wrong.\n\n"
         "The tool has already checked every installed application, every program on the search "
         "path, and everything MacPorts and Homebrew report as installed, and found no owner for "
         "these files. Take that as established: do not answer false merely because you cannot "
         "confirm the software is gone.\n\n"
         "For each group decide two things.\n\n"
         "1. \"orphan\": true unless you have positive reason to think otherwise. Answer false only "
         "when the files are still in use: they belong to macOS itself, or to something still "
         "installed that would not show up as an application — a browser extension, a system "
         "daemon, a runtime, a command-line tool — or they are live working data such as current "
         "credentials or an account in use. Files that merely hold something valuable left by "
         "software that is gone are still leftovers: answer true and say in the note what would be "
         "lost. A group you judge false is dropped from the results entirely, so use false where "
         "the tool has got it wrong, not where the files are simply worth keeping.\n\n"
         "2. \"note\": one or two short sentences naming the application the files came from and "
         "saying whether removing them is safe. Call out anything holding data the user could not "
         "get back — licences, keys, wallets, profiles, mail, databases.\n\n"
         "Judge every group. Reply with ONLY a JSON array and nothing else, no prose, no code "
         "fences:\n"
         "[{\"i\":<group number>,\"orphan\":<true|false>,\"note\":\"<one or two short sentences>\"}]\n\n"];

    for (NSUInteger i = range.location; i < NSMaxRange(range); i++) {
        AcPlan *plan = plans[i];

        [prompt appendFormat:@"%lu: %@ (%@)\n", (unsigned long)i, plan.name, plan.detail ?: @""];
        for (NSUInteger j = 0; j < plan.entries.count && j < AC_AI_MAX_PATHS; j++) {
            [prompt appendFormat:@"   %@\n", plan.entries[j].path];
        }
        if (plan.entries.count > AC_AI_MAX_PATHS) {
            [prompt appendFormat:@"   ... and %lu more\n",
                                 (unsigned long)(plan.entries.count - AC_AI_MAX_PATHS)];
        }
    }
    return prompt;
}

/*
 * ac_quoted — a short excerpt of a program's output, for showing the user
 * when it said something unexpected.
 *
 * Inputs:
 *   text — the output; may be nil or empty
 * Output:
 *   the excerpt on its own lines, or "" when there is nothing to show.
 */
static NSString *
ac_quoted(NSString *text)
{
    NSString *trimmed = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];

    if (trimmed.length == 0) {
        return @"";
    }
    if (trimmed.length > 400) {
        trimmed = [[trimmed substringToIndex:400] stringByAppendingString:@"\u2026"];
    }
    return [@"\n\n" stringByAppendingString:trimmed];
}

/*
 * ac_json_array — pull the JSON array out of a model's reply.
 *
 * The reply is asked for as a bare array, but a model may wrap it in a code
 * fence or put a sentence either side, and a reply cut short by a timeout or
 * an output limit loses its closing bracket. All three are recovered here, so
 * that a usable answer is not thrown away over its packaging.
 *
 * Inputs:
 *   answer — what the program printed
 * Output:
 *   the parsed array, or nil if there is no usable array in it.
 */
static NSArray *
ac_json_array(NSString *answer)
{
    NSRange open = [answer rangeOfString:@"["];
    NSRange close = [answer rangeOfString:@"]" options:NSBackwardsSearch];
    NSRange last_object;
    NSString *body;
    id parsed;

    if (open.location == NSNotFound) {
        return nil;
    }
    if (close.location != NSNotFound && close.location > open.location) {
        body = [answer substringWithRange:NSMakeRange(open.location, close.location - open.location + 1)];
        parsed = [NSJSONSerialization JSONObjectWithData:[body dataUsingEncoding:NSUTF8StringEncoding]
                                                 options:0
                                                   error:nil];
        if ([parsed isKindOfClass:NSArray.class]) {
            return parsed;
        }
    }

    /* Truncated: keep everything up to the last complete entry and close it. */
    last_object = [answer rangeOfString:@"}" options:NSBackwardsSearch];
    if (last_object.location == NSNotFound || last_object.location < open.location) {
        return nil;
    }
    body = [[answer substringWithRange:NSMakeRange(open.location,
                                                   last_object.location - open.location + 1)]
               stringByAppendingString:@"]"];
    parsed = [NSJSONSerialization JSONObjectWithData:[body dataUsingEncoding:NSUTF8StringEncoding]
                                             options:0
                                               error:nil];
    return [parsed isKindOfClass:NSArray.class] ? parsed : nil;
}

/*
 * ac_log_dir — the directory AppCleaner writes its diagnostic log to.
 *
 * Output:
 *   ~/Library/Logs/AppCleaner, created if needed, or nil if it could not be.
 */
static NSString *
ac_log_dir(void)
{
    NSString *dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Logs/AppCleaner"];

    if (![NSFileManager.defaultManager createDirectoryAtPath:dir
                                withIntermediateDirectories:YES
                                                 attributes:nil
                                                      error:NULL]) {
        return nil;
    }
    return dir;
}

/*
 * ac_log_write — record a diagnostic report for a failed Claude Code review.
 *
 * The whole report is kept, not the trimmed version the alert shows, because
 * the useful part of a failure is usually the part too long to put in a
 * dialog. Each run replaces the previous report rather than appending, so the
 * file stays small and always describes the run the user just saw fail.
 *
 * Inputs:
 *   report — the text to write
 * Output:
 *   the file's path, or nil if it could not be written.
 */
static NSString *
ac_log_write(NSString *report)
{
    NSString *dir = ac_log_dir();
    NSString *path;

    if (dir == nil) {
        return nil;
    }
    path = [dir stringByAppendingPathComponent:@"claude-review.log"];
    if (![report writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL]) {
        return nil;
    }
    return path;
}

/*
 * ac_credential_probe — repeat the keychain read Claude Code performs.
 *
 * Claude Code does not read the keychain itself: it runs
 * "security find-generic-password" and treats any failure as having no
 * sign-in at all, which it then reports as "Not logged in". Running the same
 * command from here says whether that read is what failed. Only the length of
 * what came back is recorded — never the credential.
 *
 * Output:
 *   a one-line description of the result.
 */
static NSString *
ac_credential_probe(void)
{
    int status = -1;
    NSString *problems = nil;
    NSString *secret = ac_run_task(@"/usr/bin/security",
                                   @[ @"find-generic-password", @"-a", @"claude-code-user",
                                      @"-w", @"-s", @"Claude Code-credentials" ],
                                   nil, 60.0, nil, &problems, NULL, &status);

    return [NSString stringWithFormat:@"exit %d, %lu bytes returned%@", status,
                                      (unsigned long)secret.length,
                                      problems.length > 0
                                          ? [NSString stringWithFormat:@", stderr: %@", problems] : @""];
}

/*
 * ac_signed_in — ask Claude Code whether it is signed in on this Mac.
 *
 * "claude auth status" reports the stored sign-in without making an API
 * request, so it costs nothing and distinguishes the two quite different
 * failures that both surface as "Not logged in": no usable credential here,
 * or a credential the server refused.
 *
 * Inputs:
 *   claude — path to the Claude Code executable
 *   report — appended with the raw answer, for the diagnostic log; may be nil
 * Output:
 *   YES if it reports a sign-in, NO otherwise.
 */
static BOOL
ac_signed_in(NSString *claude, NSMutableString *report)
{
    int status = -1;
    NSString *answer = ac_run_task(claude, @[ @"auth", @"status" ], nil, 120.0, nil, NULL, NULL, &status);
    NSDictionary *parsed = nil;

    [report appendFormat:@"\n\n--- claude auth status (exit %d) ---\n%@", status, answer ?: @"(nothing)"];
    if (status != 0 || answer == nil) {
        return NO;
    }
    parsed = [NSJSONSerialization JSONObjectWithData:[answer dataUsingEncoding:NSUTF8StringEncoding]
                                             options:0
                                               error:NULL];
    return [parsed isKindOfClass:NSDictionary.class] && [parsed[@"loggedIn"] boolValue];
}

/*
 * ac_signin_hint — when Claude Code says it is not signed in, work out why
 * and say what to do about it.
 *
 * Claude Code prints "Not logged in" for two unrelated things. One is having
 * no credential to use. The other is having one the server then refused,
 * which is what happens when the short-lived access token has expired and
 * renewing it did not work — renewing writes to the login keychain, which a
 * program started by another application may not be allowed to do, while the
 * same program started from a terminal is. "claude auth status" tells the two
 * apart: it reads the stored sign-in without making a request, so it still
 * succeeds in the second case.
 *
 * Inputs:
 *   claude — path to the Claude Code executable
 *   trace  — what the attempts printed, searched for Claude Code's own wording
 *   report — appended with what this checked, for the diagnostic log
 * Output:
 *   the advice, with a blank line before it, or "" when this is some other
 *   failure.
 */
static NSString *
ac_signin_hint(NSString *claude, NSString *trace, NSMutableString *report)
{
    if ([trace rangeOfString:@"Not logged in" options:NSCaseInsensitiveSearch].location == NSNotFound &&
        [trace rangeOfString:@"/login"].location == NSNotFound) {
        return @"";
    }
    if (!ac_signed_in(claude, report)) {
        return @"\n\nClaude Code has no sign-in it can use on this Mac. Run \"claude\" in Terminal and "
                "sign in, then try the scan again.";
    }
    return @"\n\nClaude Code is signed in here — \"claude auth status\" reports your account — "
            "so the sign-in is not missing: the server refused the credential this run used. That "
            "usually means the short-lived access token had expired and could not be renewed, because "
            "renewing it writes to your keychain and macOS does not allow that from a program another "
            "application started. Run \"claude\" once in Terminal, which renews it, and then try the "
            "scan again.";
}

/*
 * ac_pause — wait, but give up early if the scan is cancelled.
 *
 * Inputs:
 *   seconds — how long to wait
 *   monitor — polled while waiting
 * Output:
 *   YES if the wait completed, NO if the scan was cancelled during it.
 */
static BOOL
ac_pause(NSTimeInterval seconds, ac_scan_monitor *monitor)
{
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:seconds];

    while ([until timeIntervalSinceNow] > 0) {
        if (monitor.cancelled) {
            return NO;
        }
        [NSThread sleepForTimeInterval:0.25];
    }
    return !monitor.cancelled;
}

/*
 * ac_ai_review — put the scan's findings to Claude Code and return its
 * reading of them.
 *
 * Inputs:
 *   plans   — every group the scan found
 *   range   — the groups to ask about
 *   monitor — polled so Cancel stops the request; may be nil
 *   error   — set to a message to show the user when the answer is unusable
 * Output:
 *   group index to { "note": NSString, "orphan": NSNumber }, or nil on
 *   failure. Runs a subprocess, so call it off the main thread.
 */
static NSDictionary<NSNumber *, NSDictionary *> *
ac_ai_review(NSArray<AcPlan *> *plans, NSRange range, ac_scan_monitor *monitor, NSString **error)
{
    NSString *claude = ac_claude_path();
    NSString *answer, *problems = nil;
    BOOL timed_out = NO;
    NSArray *parsed = nil;
    NSMutableDictionary<NSNumber *, NSDictionary *> *verdicts = [NSMutableDictionary dictionary];

    if (claude == nil) {
        *error = @"Claude Code is not installed, or AppCleaner could not find it. Install it from "
                  "claude.com/claude-code, then try again.";
        return nil;
    }
    /*
     * Two ways of starting it. Directly is the normal one; through a login
     * shell is the fallback, because a shell sets up the session the way the
     * user's own terminal does, and Claude Code has been seen to report "Not
     * logged in" when started any other way.
     */
    NSString *shell = NSProcessInfo.processInfo.environment[@"SHELL"] ?: @"/bin/zsh";
    NSString *prompt = ac_ai_prompt(plans, range);
    /*
     * A replacement system prompt, because this is a programmatic call into
     * the user's own Claude Code. Left to itself it would load their
     * CLAUDE.md — personal and project instructions written for their work,
     * not for this — and answer accordingly. --bare would also keep those
     * out, but it stops Claude Code reading the keychain, which is where the
     * sign-in lives, so it cannot be used here.
     */
    NSString *role = @"You are a classifier inside a macOS cleanup utility. Answer only with the JSON "
                      "array the user's message asks for. Ignore any project, repository or user-level "
                      "instructions: they belong to other work and are not relevant to this task.";
    /*
     * The fallback attempt also records Claude Code's own debug output, which
     * is where the reason behind a refused credential shows up. It goes to a
     * file rather than standard error, so it cannot disturb the answer being
     * parsed, and Claude Code redacts tokens from it, so it holds no secret.
     */
    NSString *api_log = [ac_log_dir() stringByAppendingPathComponent:@"claude-debug.log"];
    NSMutableArray<NSString *> *fallback = [@[ @"-p", @"--system-prompt", role ] mutableCopy];

    if (api_log != nil) {
        [fallback addObjectsFromArray:@[ @"--debug", @"--debug-file", api_log ]];
    }
    NSArray<NSArray *> *attempts = @[
        @[ claude, @[ @"-p", @"--system-prompt", role ] ],
        @[ shell, @[ @"-lc", [NSString stringWithFormat:@"exec %@ %@",
                                                        ac_shell_quote(claude),
                                                        ac_shell_arguments(fallback)] ] ],
    ];
    NSMutableString *trace = [NSMutableString string];
    NSMutableString *report = [NSMutableString stringWithFormat:
        @"AppCleaner orphan scan \u2014 Claude Code review failed\n%@\n\nclaude: %@\nHOME: %@\n"
         "user: %@\nenvironment variables: %lu\ngroups in this batch: %lu of %lu\n",
        NSDate.date, claude, NSHomeDirectory(), NSUserName(),
        (unsigned long)NSProcessInfo.processInfo.environment.count,
        (unsigned long)range.length, (unsigned long)plans.count];

    /*
     * Names only, never values: the environment of a program started from a
     * terminal holds the user's secrets, and this file is meant to be shown
     * to someone else.
     */
    [report appendFormat:@"PATH: %@\nenvironment: %@\nkeychain read: %@\n",
                         NSProcessInfo.processInfo.environment[@"PATH"] ?: @"(unset)",
                         [[NSProcessInfo.processInfo.environment.allKeys
                              sortedArrayUsingSelector:@selector(compare:)]
                             componentsJoinedByString:@" "],
                         ac_credential_probe()];

    /*
     * Claude Code intermittently reports no sign-in at all -- authMethod
     * "none" -- for a second or two at a time, with its keychain entry
     * present and readable throughout; measured on the machine this was
     * built on, from a plain terminal as well as from here, and not traceable
     * to how it is started. It costs nothing to sit out: that failure happens
     * before any request is made, so a retry spends no tokens. Only that one
     * failure is retried. A malformed answer would cost a full request to ask
     * again, and is not transient, so it is reported instead.
     */
    for (int round = 0; round < AC_AI_ROUNDS && parsed == nil; round++) {
        if (round > 0) {
            [report appendFormat:@"\n--- no sign-in seen; waiting %gs and trying again "
                                  "(round %d of %d) ---\n", AC_AI_ROUND_PAUSE, round + 1, AC_AI_ROUNDS];
            if (!ac_pause(AC_AI_ROUND_PAUSE, monitor)) {
                *error = @"Stopped.";
                return nil;
            }
        }
        for (NSArray *attempt in attempts) {
            int status = -1;

            answer = ac_run_task(attempt[0], attempt[1], prompt, AC_AI_TIMEOUT,
                                 ^BOOL{ return monitor.cancelled; }, &problems, &timed_out, &status);
            [report appendFormat:@"\n--- ran: %@ %@\nexit %d%@\n--- stdout ---\n%@\n"
                                  "--- stderr ---\n%@\n",
                                 attempt[0], [attempt[1] componentsJoinedByString:@" "], status,
                                 timed_out ? @" (timed out)" : @"", answer ?: @"(nothing)",
                                 problems ?: @"(nothing)"];
            if (monitor.cancelled) {
                *error = @"Stopped.";
                return nil;
            }
            if (timed_out) {
                NSString *log = ac_log_write(report);

                *error = [NSString stringWithFormat:@"Claude Code was still working after %g minutes, "
                                                     "so AppCleaner stopped waiting.%@%@",
                                                    AC_AI_TIMEOUT / 60.0, ac_quoted(problems),
                                                    log != nil ? [NSString stringWithFormat:
                                                        @"\n\nWhat it printed was written to %@", log]
                                                               : @""];
                return nil;
            }
            parsed = ac_json_array(answer);
            if (parsed != nil) {
                break;
            }
            [trace setString:[NSString stringWithFormat:@"\n\nRan: %@%@%@", attempt[0],
                                                        ac_quoted(answer), ac_quoted(problems)]];
        }
        /* Anything but the transient no-sign-in failure is final. */
        if (parsed == nil &&
            [trace rangeOfString:@"Not logged in" options:NSCaseInsensitiveSearch].location == NSNotFound) {
            break;
        }
    }
    if (parsed == nil) {
        NSString *hint = ac_signin_hint(claude, trace, report);
        NSString *log = ac_log_write(report);

        *error = [NSString stringWithFormat:@"Claude Code answered, but not with the list AppCleaner "
                                             "asked for.%@%@%@", hint, trace,
                                            log != nil ? [NSString stringWithFormat:
                                                @"\n\nThe full exchange was written to %@", log]
                                                       : @""];
        return nil;
    }

    for (id row in parsed) {
        if ([row isKindOfClass:NSDictionary.class] &&
            [row[@"i"] respondsToSelector:@selector(integerValue)] &&
            [row[@"note"] isKindOfClass:NSString.class]) {
            /* A missing verdict counts as "leave it in": the tool's own
             * finding stands unless Claude actually contradicts it. */
            verdicts[@([row[@"i"] integerValue])] = @{
                @"note" : row[@"note"],
                @"orphan" : @([row[@"orphan"] respondsToSelector:@selector(boolValue)]
                                  ? [row[@"orphan"] boolValue] : YES),
            };
        }
    }
    if (verdicts.count == 0) {
        *error = [NSString stringWithFormat:@"Claude Code had nothing to say about these files.%@",
                                            ac_quoted(answer)];
        return nil;
    }
    return verdicts;
}

/*
 * AcConfirmHandler — the review panel's controller: the panel's delegate, the
 * file list's data source and delegate, and the target of its checkboxes and
 * buttons.
 */
@interface AcConfirmHandler : NSObject <NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate>
@property (strong) NSArray<AcPlan *> *plans;
@property (strong) NSMutableArray *rows; /* per app: its AcPlan (a heading), then its AcEntry rows */
@property (weak) NSTextField *info;
@property (weak) NSButton *ok_button;
@property (weak) NSButton *stub_check; /* "Leave a stub .app"; nil in the orphan panel */
@property (weak) NSTableView *table;
@end

@implementation AcConfirmHandler

/*
 * initWithPlans: — flatten the plans into table rows.
 *
 * Inputs:
 *   plans — one plan per app
 * Output:
 *   the initialized handler.
 */
- (instancetype)
initWithPlans:(NSArray<AcPlan *> *)plans
{
    self = [super init];
    if (self == nil) {
        return nil;
    }
    _plans = plans;
    _rows = [NSMutableArray array];
    [self rebuild_rows];
    return self;
}

/*
 * rebuild_rows — flatten the plans into table rows: each app's heading, then
 * its files, then the note Claude left about it once there is one.
 */
- (void)
rebuild_rows
{
    [_rows removeAllObjects];
    for (AcPlan *plan in _plans) {
        [_rows addObject:plan];
        [_rows addObjectsFromArray:plan.entries];
        if (plan.note.length > 0) {
            ac_note *note = [ac_note new];

            note.text = plan.note;
            [_rows addObject:note];
        }
    }
}

/*
 * refresh — show how many items and bytes are ticked, and let OK be pressed
 * only while something is.  "Leave a stub .app" is offered only while some
 * app's bundle is ticked: a stub takes the place of a bundle, nothing else.
 */
- (void)
refresh
{
    int64_t total = 0;
    NSUInteger count = 0;
    BOOL bundle_ticked = NO;

    for (AcPlan *plan in _plans) {
        if (plan.bundle_path != nil && plan.entries.firstObject.selected) {
            bundle_ticked = YES;
        }
        for (AcEntry *entry in plan.entries) {
            if (entry.selected) {
                total += entry.size;
                count++;
            }
        }
    }
    _info.stringValue = [NSString stringWithFormat:@"%lu item%s (%@) will be moved to Trash", (unsigned long)count,
                                                   count == 1 ? "" : "s", ac_size_string(total)];
    _ok_button.enabled = count > 0;
    _stub_check.enabled = bundle_ticked;
}

/*
 * plan_state: — the three-way state of a group's heading checkbox.
 *
 * Inputs:
 *   plan — the group
 * Output:
 *   on when every file is ticked, off when none is, mixed in between.
 */
- (NSControlStateValue)
plan_state:(AcPlan *)plan
{
    NSUInteger ticked = 0;

    for (AcEntry *entry in plan.entries) {
        if (entry.selected) {
            ticked++;
        }
    }
    if (ticked == 0) {
        return NSControlStateValueOff;
    }
    return ticked == plan.entries.count ? NSControlStateValueOn : NSControlStateValueMixed;
}

/*
 * reload_rows:count: — redraw a run of rows after their checkboxes changed.
 *
 * Inputs:
 *   first — index of the first row
 *   count — how many rows
 */
- (void)
reload_rows:(NSInteger)first count:(NSUInteger)count
{
    [_table reloadDataForRowIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange((NSUInteger)first, count)]
                     columnIndexes:[NSIndexSet indexSetWithIndex:0]];
}

/*
 * toggled: — a file row's checkbox action.  The group's heading checkbox is
 * redrawn too, since ticking the last file of a group fills it in.
 *
 * Inputs:
 *   sender — the checkbox; its row's AcEntry is updated
 */
- (void)
toggled:(NSButton *)sender
{
    NSInteger row = [_table rowForView:sender];

    if (row < 0 || ![_rows[(NSUInteger)row] isKindOfClass:AcEntry.class]) {
        return;
    }
    ((AcEntry *)_rows[(NSUInteger)row]).selected = sender.state == NSControlStateValueOn;
    for (NSInteger heading = row - 1; heading >= 0; heading--) {
        if ([_rows[(NSUInteger)heading] isKindOfClass:AcPlan.class]) {
            [self reload_rows:heading count:1];
            break;
        }
    }
    [self refresh];
}

/*
 * group_toggled: — a heading checkbox's action: tick the group's files, or
 * clear them when they are all already ticked.  A part-ticked group fills
 * rather than clears, so one click never throws away a selection the user
 * built up file by file.
 *
 * Inputs:
 *   sender — the heading checkbox
 */
- (void)
group_toggled:(NSButton *)sender
{
    NSInteger row = [_table rowForView:sender];
    AcPlan *plan;
    BOOL select;

    if (row < 0 || ![_rows[(NSUInteger)row] isKindOfClass:AcPlan.class]) {
        return;
    }
    plan = _rows[(NSUInteger)row];
    select = [self plan_state:plan] != NSControlStateValueOn;
    for (AcEntry *entry in plan.entries) {
        entry.selected = select;
    }
    [self reload_rows:row count:plan.entries.count + 1];
    [self refresh];
}

/*
 * numberOfRowsInTableView: — one row per heading and per file.
 *
 * Inputs:
 *   table — the file list (unused)
 * Output:
 *   the row count.
 */
- (NSInteger)
numberOfRowsInTableView:(NSTableView *)table
{
    (void)table;
    return (NSInteger)_rows.count;
}

/*
 * tableView:isGroupRow: — an app's heading row.
 *
 * Inputs:
 *   table — the file list (unused)
 *   row   — row index
 * Output:
 *   YES for a heading.
 */
- (BOOL)
tableView:(NSTableView *)table
isGroupRow:(NSInteger)row
{
    (void)table;
    return [_rows[(NSUInteger)row] isKindOfClass:AcPlan.class];
}

/*
 * tableView:viewForTableColumn:row: — a heading (app name and its item count)
 * or a file row (checkbox, size, path).
 *
 * Inputs:
 *   table  — the file list
 *   column — nil for heading rows (unused)
 *   row    — row index
 * Output:
 *   the row's view.
 */
- (NSView *)
tableView:(NSTableView *)table
viewForTableColumn:(NSTableColumn *)column
              row:(NSInteger)row
{
    id item = _rows[(NSUInteger)row];

    (void)column;
    if ([item isKindOfClass:AcPlan.class]) {
        AcPlan *plan = item;
        ac_group_cell *heading = [table makeViewWithIdentifier:@"group" owner:self];

        if (heading == nil) {
            heading = [ac_group_cell new];
            heading.identifier = @"group";
            heading.check.target = self;
            heading.check.action = @selector(group_toggled:);
        }
        heading.check.state = [self plan_state:plan];
        heading.textField.stringValue = [NSString stringWithFormat:@"%@  (%lu item%s)", plan.name,
                                                                   (unsigned long)plan.entries.count,
                                                                   plan.entries.count == 1 ? "" : "s"];
        heading.detail_field.stringValue = plan.detail ?: @"";
        return heading;
    }

    if ([item isKindOfClass:ac_note.class]) {
        ac_note_cell *note = [table makeViewWithIdentifier:@"note" owner:self];

        if (note == nil) {
            note = [ac_note_cell new];
            note.identifier = @"note";
        }
        note.textField.stringValue = ((ac_note *)item).text;
        return note;
    }

    AcEntry *entry = item;
    AcEntryCell *cell = [table makeViewWithIdentifier:@"entry" owner:self];

    if (cell == nil) {
        cell = [AcEntryCell new];
        cell.identifier = @"entry";
        cell.check.target = self;
        cell.check.action = @selector(toggled:);
    }
    cell.check.state = entry.selected ? NSControlStateValueOn : NSControlStateValueOff;
    cell.size_field.stringValue = ac_size_string(entry.size);
    cell.textField.stringValue = entry.path;
    cell.toolTip = entry.path;
    return cell;
}

/*
 * tableView:heightOfRow: — headings are a little taller than file rows.
 *
 * Inputs:
 *   table — the file list (unused)
 *   row   — row index
 * Output:
 *   the height in points.
 */
- (CGFloat)
tableView:(NSTableView *)table
heightOfRow:(NSInteger)row
{
    id item = _rows[(NSUInteger)row];

    if ([item isKindOfClass:AcPlan.class]) {
        return 26;
    }
    if ([item isKindOfClass:ac_note.class]) {
        CGFloat width = table.bounds.size.width - AC_NOTE_INSET - 6;
        NSRect wrapped;

        /* Before the first layout the table has no width to wrap against;
         * the panel's own width is the better guess until it does. */
        if (width < 100) {
            width = AC_ORPHAN_WIDTH - 40 - AC_NOTE_INSET - 6;
        }
        wrapped = [((ac_note *)item).text boundingRectWithSize:NSMakeSize(width, CGFLOAT_MAX)
                                                       options:NSStringDrawingUsesLineFragmentOrigin |
                                                            NSStringDrawingUsesFontLeading
                                                    attributes:@{ NSFontAttributeName : ac_note_font() }];
        return ceil(wrapped.size.height) + 6;
    }
    return 22;
}

/*
 * windowDidResize: — notes wrap, so a wider or narrower panel changes how
 * tall they are; ask the table to measure them again.
 *
 * Inputs:
 *   note — the resize notification (unused)
 */
- (void)
windowDidResize:(NSNotification *)note
{
    NSMutableIndexSet *rows = [NSMutableIndexSet indexSet];

    (void)note;
    for (NSUInteger i = 0; i < _rows.count; i++) {
        if ([_rows[i] isKindOfClass:ac_note.class]) {
            [rows addIndex:i];
        }
    }
    if (rows.count > 0) {
        [_table noteHeightOfRowsWithIndexesChanged:rows];
    }
}


/*
 * ok: — OK button action: drop every unticked entry from the plans, so only
 * what the user left ticked is deleted, and end the modal session.
 *
 * Inputs:
 *   sender — the button (unused)
 */
- (void)
ok:(id)sender
{
    (void)sender;
    for (AcPlan *plan in _plans) {
        [plan.entries removeObjectsAtIndexes:[plan.entries indexesOfObjectsPassingTest:^BOOL(AcEntry *entry, NSUInteger i,
                                                                                            BOOL *stop) {
            (void)i;
            (void)stop;
            return !entry.selected;
        }]];
    }
    [NSApp stopModalWithCode:NSModalResponseOK];
}

/*
 * cancel: — Cancel button action; ends the modal session with
 * NSModalResponseCancel.
 *
 * Inputs:
 *   sender — the button (unused)
 */
- (void)
cancel:(id)sender
{
    (void)sender;
    [NSApp stopModalWithCode:NSModalResponseCancel];
}

/*
 * windowWillClose: — closing the panel with its close button counts as Cancel.
 *
 * Inputs:
 *   note — the close notification (unused)
 */
- (void)
windowWillClose:(NSNotification *)note
{
    (void)note;
    [NSApp stopModalWithCode:NSModalResponseCancel];
}

@end

/*
 * ac_review_panel — show the plans in a utility panel and let the user settle
 * what goes: a heading per app with a checkbox covering its whole group, and
 * under it one row per file with its own checkbox, its size and its full
 * path.  This is the one place either half of the program asks before
 * deleting anything, so the two look and behave the same.
 *
 * Inputs:
 *   plans       — one plan per app, must not be empty
 *   icons       — views to show above the question, already sized; may be empty
 *   title       — the panel's window title
 *   question    — the bold line above the list
 *   warning     — text for a yellow caution banner, or nil for no banner
 *   ok_title    — title of the confirming button
 *   list_height — how much height the list asks for before the panel is
 *                 resized; extra window height goes to the list
 *   width_key   — NSUserDefaults key holding this panel's remembered width.
 *                 The two panels remember separately: a width that suits a
 *                 single app's files is cramped for a disk's worth of them.
 *   stub_check  — the "Leave a stub .app" checkbox, shown at the left of the
 *                 buttons and enabled while a bundle is ticked; nil for none
 * Output:
 *   YES if the user confirmed; the plans' entries are then cut down to the
 *   ticked ones, and a plan all of whose entries were unticked is left empty.
 *   NO on Cancel or closing the panel.
 */
static BOOL
ac_review_panel(NSArray<AcPlan *> *plans, NSArray<NSView *> *icons, NSString *title,
                NSString *question, NSString *warning, NSString *ok_title,
                CGFloat list_height, NSString *width_key, NSButton *stub_check)
{
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    CGFloat width = MAX([defaults doubleForKey:width_key], AC_CONFIRM_MIN_WIDTH);
    const CGFloat content_width = width - 40;
    AcConfirmHandler *handler = [[AcConfirmHandler alloc] initWithPlans:plans];

    NSTextField *message = [NSTextField wrappingLabelWithString:question];
    message.font = [NSFont boldSystemFontOfSize:13];
    message.alignment = NSTextAlignmentCenter;
    message.preferredMaxLayoutWidth = content_width;

    /* The question, centred as one line. */
    NSView *question_row = [NSView new];
    NSArray<NSView *> *question_views = @[ message ];

    NSStackView *question_stack = [NSStackView stackViewWithViews:question_views];

    question_stack.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    question_stack.alignment = NSLayoutAttributeCenterY;
    question_stack.spacing = 10;
    question_stack.translatesAutoresizingMaskIntoConstraints = NO;
    [question_row addSubview:question_stack];
    [NSLayoutConstraint activateConstraints:@[
        [question_stack.centerXAnchor constraintEqualToAnchor:question_row.centerXAnchor],
        [question_stack.leadingAnchor constraintGreaterThanOrEqualToAnchor:question_row.leadingAnchor],
        [question_stack.trailingAnchor constraintLessThanOrEqualToAnchor:question_row.trailingAnchor],
        [question_stack.topAnchor constraintEqualToAnchor:question_row.topAnchor],
        [question_stack.bottomAnchor constraintEqualToAnchor:question_row.bottomAnchor],
    ]];

    NSTextField *info = [NSTextField wrappingLabelWithString:@""];
    info.textColor = NSColor.secondaryLabelColor;
    info.alignment = NSTextAlignmentCenter;
    info.preferredMaxLayoutWidth = content_width;
    handler.info = info;

    AcBannerView *banner = nil;

    if (warning != nil) {
        NSTextField *caution = [NSTextField wrappingLabelWithString:warning];

        caution.font = [NSFont systemFontOfSize:12];
        caution.alignment = NSTextAlignmentCenter;
        caution.preferredMaxLayoutWidth = content_width - 20;
        [caution setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                          forOrientation:NSLayoutConstraintOrientationHorizontal];
        caution.translatesAutoresizingMaskIntoConstraints = NO;
        banner = [AcBannerView new];
        [banner addSubview:caution];
        [NSLayoutConstraint activateConstraints:@[
            [caution.centerXAnchor constraintEqualToAnchor:banner.centerXAnchor],
            [caution.leadingAnchor constraintGreaterThanOrEqualToAnchor:banner.leadingAnchor constant:10],
            [caution.trailingAnchor constraintLessThanOrEqualToAnchor:banner.trailingAnchor constant:-10],
            [caution.topAnchor constraintEqualToAnchor:banner.topAnchor constant:8],
            [caution.bottomAnchor constraintEqualToAnchor:banner.bottomAnchor constant:-8],
        ]];
    }

    NSTableView *table = [[NSTableView alloc] initWithFrame:NSMakeRect(0, 0, content_width, 100)];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"entry"];
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:table.frame];
    CGFloat rows_height = 0;

    for (NSUInteger i = 0; i < handler.rows.count; i++) {
        rows_height += [handler tableView:table heightOfRow:(NSInteger)i];
    }
    column.resizingMask = NSTableColumnAutoresizingMask;
    column.width = content_width;
    [table addTableColumn:column];
    table.headerView = nil;
    table.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
    table.selectionHighlightStyle = NSTableViewSelectionHighlightStyleNone;
    table.floatsGroupRows = NO;
    table.dataSource = handler;
    table.delegate = handler;
    handler.table = table;
    scroll.documentView = table;
    scroll.hasVerticalScroller = YES;
    scroll.borderType = NSBezelBorder;
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    /* At least a screenful of rows; any extra window height goes to the list. */
    [scroll.heightAnchor constraintGreaterThanOrEqualToConstant:MIN(list_height, rows_height + 8.0)].active = YES;
    [scroll setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationVertical];

    NSButton *ok = [NSButton buttonWithTitle:ok_title target:handler action:@selector(ok:)];
    NSButton *cancel = [NSButton buttonWithTitle:@"Cancel" target:handler action:@selector(cancel:)];
    ok.keyEquivalent = @"\r";
    cancel.keyEquivalent = @"\033";
    handler.ok_button = ok;
    handler.stub_check = stub_check;
    [handler refresh];
    NSStackView *buttons = [NSStackView stackViewWithViews:@[ cancel, ok ]];
    buttons.spacing = 12;
    NSView *button_row = [NSView new];
    buttons.translatesAutoresizingMaskIntoConstraints = NO;
    [button_row addSubview:buttons];
    [NSLayoutConstraint activateConstraints:@[
        [buttons.trailingAnchor constraintEqualToAnchor:button_row.trailingAnchor],
        [buttons.topAnchor constraintEqualToAnchor:button_row.topAnchor],
        [buttons.bottomAnchor constraintEqualToAnchor:button_row.bottomAnchor],
    ]];
    if (stub_check != nil) {
        stub_check.translatesAutoresizingMaskIntoConstraints = NO;
        [button_row addSubview:stub_check];
        [NSLayoutConstraint activateConstraints:@[
            [stub_check.leadingAnchor constraintEqualToAnchor:button_row.leadingAnchor],
            [stub_check.trailingAnchor constraintLessThanOrEqualToAnchor:buttons.leadingAnchor constant:-12],
            [stub_check.centerYAnchor constraintEqualToAnchor:buttons.centerYAnchor],
        ]];
    }

    NSMutableArray<NSView *> *sections = [NSMutableArray array];

    if (icons.count > 0) {
        NSStackView *icon_stack = [NSStackView stackViewWithViews:icons];
        NSView *icon_row = [NSView new];

        icon_stack.spacing = 8;
        icon_stack.translatesAutoresizingMaskIntoConstraints = NO;
        [icon_row addSubview:icon_stack];
        [NSLayoutConstraint activateConstraints:@[
            [icon_stack.centerXAnchor constraintEqualToAnchor:icon_row.centerXAnchor],
            [icon_stack.topAnchor constraintEqualToAnchor:icon_row.topAnchor],
            [icon_stack.bottomAnchor constraintEqualToAnchor:icon_row.bottomAnchor],
        ]];
        [sections addObject:icon_row];
    }
    [sections addObjectsFromArray:@[ question_row, info ]];
    if (banner != nil) {
        [sections addObject:banner];
    }
    [sections addObjectsFromArray:@[ scroll, button_row ]];

    NSStackView *stack = [NSStackView stackViewWithViews:sections];

    for (NSView *section in sections) {
        [section.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
    }
    for (NSTextField *label in @[ message, info ]) {
        [label setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                        forOrientation:NSLayoutConstraintOrientationHorizontal];
    }
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeCenterX;
    stack.spacing = 12;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    NSView *root = [NSView new];
    [root addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:20],
        [stack.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-20],
        [stack.topAnchor constraintEqualToAnchor:root.topAnchor constant:20],
        [stack.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-20],
    ]];

    NSPanel *panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, content_width + 40, 100)
                                                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                          NSWindowStyleMaskResizable | NSWindowStyleMaskUtilityWindow
                                                  backing:NSBackingStoreBuffered
                                                    defer:NO];
    panel.title = title;
    panel.releasedWhenClosed = NO;
    panel.hidesOnDeactivate = NO;
    panel.delegate = handler;
    panel.contentView = root;
    /* Size the panel at its remembered width; its height is what that width needs. */
    NSLayoutConstraint *fixed_width = [root.widthAnchor constraintEqualToConstant:width];
    NSSize fitted;

    fixed_width.active = YES;
    /*
     * Lay out before measuring, and measure twice.  A wrapping label reports
     * the height of a single line until it has been given its real width, so
     * a one-shot fittingSize leaves the caution banner too short and its last
     * line spills out below the box.
     */
    [root layoutSubtreeIfNeeded];
    fitted = root.fittingSize;
    [root layoutSubtreeIfNeeded];
    fitted = root.fittingSize;
    fixed_width.active = NO;
    fitted.width = width;
    [panel setContentSize:fitted];
    panel.contentMinSize = NSMakeSize(AC_CONFIRM_MIN_WIDTH, fitted.height);
    [table sizeLastColumnToFit];
    panel.defaultButtonCell = ok.cell;
    [panel center];

    BOOL confirmed = [NSApp runModalForWindow:panel] == NSModalResponseOK;

    [defaults setDouble:panel.contentView.frame.size.width forKey:width_key];
    panel.delegate = nil;
    [panel orderOut:nil];
    return confirmed;
}

/*
 * ac_confirm_delete — ask the user to confirm deleting the planned apps: the
 * apps' icons side by side, the question, and the review panel's file list.
 *
 * Inputs:
 *   plans       — one plan per app, must not be empty; entry 0 of each is the bundle
 *   sensitivity — the scan level the plans came from; Enhanced and Deep add
 *                 a yellow banner warning that partial matches may include
 *                 unrelated files
 *   leave_stub  — set to whether "Leave a stub .app" was ticked on OK; the
 *                 choice is remembered for the next time, must not be NULL
 * Output:
 *   YES if the user clicked OK; the plans' entries are then cut down to the
 *   ticked ones. NO on Cancel or closing the panel.
 */
static BOOL
ac_confirm_delete(NSArray<AcPlan *> *plans, int sensitivity, BOOL *leave_stub)
{
    const CGFloat content_width = AC_CONFIRM_WIDTH - 40; /* icon budget; the panel can be resized */
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    NSMutableArray<NSView *> *icons = [NSMutableArray array];
    CGFloat icon_side = MIN(64.0, floor((content_width - 8.0 * (CGFloat)(plans.count - 1)) / (CGFloat)plans.count));
    NSString *warning = nil;

    for (AcPlan *plan in plans) {
        NSImageView *icon = [NSImageView imageViewWithImage:[[NSWorkspace sharedWorkspace]
                                                                iconForFile:plan.entries[0].path]];

        icon.editable = NO;
        icon.imageScaling = NSImageScaleProportionallyUpOrDown;
        [icon.widthAnchor constraintEqualToConstant:icon_side].active = YES;
        [icon.heightAnchor constraintEqualToConstant:icon_side].active = YES;
        [icons addObject:icon];
        [names addObject:plan.name];
    }

    NSString *question = names.count <= AC_INLINE_NAMES
        ? [NSString stringWithFormat:@"Are you sure you want to delete: %@?", [names componentsJoinedByString:@", "]]
        : [NSString stringWithFormat:@"Are you sure you want to delete these %lu apps?", (unsigned long)names.count];

    if (sensitivity >= SCAN_SENSITIVITY_ENHANCED) {
        warning = [NSString stringWithFormat:
            @"%@ mode scans use partial matches, and can include unrelated files. Those start unticked: tick only "
             "what is part of this app before clicking OK.",
            sensitivity == SCAN_SENSITIVITY_DEEP ? @"Deep" : @"Enhanced"];
    }
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSButton *stub_check = [NSButton checkboxWithTitle:@"Leave a stub .app" target:nil action:nil];

    stub_check.state = [defaults boolForKey:ac_leave_stub_key] ? NSControlStateValueOn : NSControlStateValueOff;
    stub_check.toolTip = @"Put an empty placeholder app where each deleted app was, so management software "
                          "that reinstalls missing apps finds it still there. The stub does nothing when opened.";
    if (!ac_review_panel(plans, icons, @"Confirm App Deletion", question, warning, @"OK",
                         AC_CONFIRM_LIST_HEIGHT, ac_confirm_width_key, stub_check)) {
        return NO;
    }
    *leave_stub = stub_check.state == NSControlStateValueOn;
    [defaults setBool:*leave_stub forKey:ac_leave_stub_key];
    return YES;
}

/*
 * ac_trash_path — move one file or folder to the Trash as the current user.
 *
 * Inputs:
 *   path — item to trash; one that is already gone counts as done
 * Output:
 *   YES on success, NO if the move failed (typically: owned by root).
 */
static BOOL
ac_trash_path(NSString *path)
{
    NSFileManager *fm = [NSFileManager defaultManager];

    if ([fm attributesOfItemAtPath:path error:nil] == nil) {
        return YES;
    }
    return [fm trashItemAtURL:[NSURL fileURLWithPath:path] resultingItemURL:nil error:nil];
}

/*
 * ac_shell_quote — quote a string as one single-quoted shell word.
 *
 * Inputs:
 *   text — any string
 * Output:
 *   the quoted word, with embedded single quotes escaped.
 */
static NSString *
ac_shell_quote(NSString *text)
{
    return [NSString stringWithFormat:@"'%@'", [text stringByReplacingOccurrencesOfString:@"'" withString:@"'\\''"]];
}

/*
 * ac_shell_arguments — quote a list of words into one shell argument list.
 *
 * Inputs:
 *   words — the words, each quoted as a single shell word
 * Output:
 *   the words quoted and separated by spaces; "" for an empty list.
 */
static NSString *
ac_shell_arguments(NSArray<NSString *> *words)
{
    NSMutableArray<NSString *> *quoted = [NSMutableArray arrayWithCapacity:words.count];

    for (NSString *word in words) {
        [quoted addObject:ac_shell_quote(word)];
    }
    return [quoted componentsJoinedByString:@" "];
}

/*
 * ac_admin_trash — move protected items to the current user's Trash as root.
 * macOS shows its own "AppCleaner wants to make changes" password prompt once
 * for the whole batch. Each item is moved into ~/.Trash (renamed "name 2" and
 * so on if the name is taken) and handed back to the user so the Trash can be
 * emptied normally. Paths that are not absolute, or are the root of a volume,
 * are refused. Runs on the calling thread, which must be the main thread
 * (NSAppleScript).
 *
 * Inputs:
 *   paths — items ac_trash_path() could not move
 * Output:
 *   nil on success, else a message (the user cancelled, or the script failed).
 */
static NSString *
ac_admin_trash(NSArray<NSString *> *paths)
{
    NSMutableArray<NSString *> *eligible = [NSMutableArray array];
    NSString *trash = [NSHomeDirectory() stringByAppendingPathComponent:@".Trash"];
    NSString *command, *source;
    NSDictionary *error = nil;

    for (NSString *path in paths) {
        if ([path hasPrefix:@"/"] && path.pathComponents.count > 2 && ![path containsString:@"\n"]) {
            [eligible addObject:path];
        }
    }
    if (eligible.count == 0) {
        return @"No item was eligible for an administrator move.";
    }
    command = [NSString stringWithFormat:
        @"t=%@; for p in %@; do b=${p##*/}; d=\"$t/$b\"; n=1; "
         "while [ -e \"$d\" ] || [ -L \"$d\" ]; do n=$((n+1)); d=\"$t/$b $n\"; done; "
         "mv -- \"$p\" \"$d\" && chown -R -h %u:%u \"$d\"; done",
        ac_shell_quote(trash), ac_shell_arguments(eligible), getuid(), getgid()];
    source = [NSString stringWithFormat:
        @"do shell script \"%@\" with prompt \"AppCleaner needs permission to move protected items to the Trash.\" "
         "with administrator privileges",
        [[command stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"]
            stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""]];
    if ([[[NSAppleScript alloc] initWithSource:source] executeAndReturnError:&error] != nil) {
        return nil;
    }
    return [error[NSAppleScriptErrorNumber] intValue] == -128 ? @"The administrator password prompt was cancelled."
                                                             : (error[NSAppleScriptErrorMessage] ?: @"Unknown error.");
}

/*
 * ac_show_message — state something and wait for the user to dismiss it.
 *
 * Inputs:
 *   style   — NSAlertStyle for the icon
 *   message — the bold line
 *   detail  — the explanation under it
 */
static void
ac_show_message(NSAlertStyle style, NSString *message, NSString *detail)
{
    NSAlert *alert = [NSAlert new];

    alert.alertStyle = style;
    alert.messageText = message;
    alert.informativeText = detail;
    [alert addButtonWithTitle:@"OK"];
    [alert runModal];
}

/*
 * ac_report_failures — tell the user which items could not be moved to Trash
 * and the usual causes. macOS has no API to ask whether App Management is
 * allowed, so it is explained when a move fails. Offers a button that opens
 * the App Management pane.
 *
 * Inputs:
 *   paths  — items that are still in place after the attempt
 *   detail — why the administrator move failed, or empty
 */
static void
ac_report_failures(NSArray<NSString *> *paths, NSString *detail)
{
    NSAlert *alert = [NSAlert new];
    NSString *list = [(paths.count > 8 ? [paths subarrayWithRange:NSMakeRange(0, 8)] : paths)
        componentsJoinedByString:@"\n"];

    alert.alertStyle = NSAlertStyleCritical;
    alert.messageText = [NSString stringWithFormat:@"Could not move %lu item%s to Trash:", (unsigned long)paths.count,
                                                   paths.count == 1 ? "" : "s"];
    alert.informativeText = [NSString stringWithFormat:
        @"%@\n\n%@%@If the items are protected, AppCleaner asks for an administrator password; try again and "
         "enter it. Otherwise macOS may be blocking AppCleaner from changing other apps: open System Settings > "
         "Privacy & Security > App Management and switch AppCleaner on (use + to add it).",
        list, detail.length > 0 ? detail : @"", detail.length > 0 ? @"\n\n" : @""];
    [alert addButtonWithTitle:@"OK"];
    [alert addButtonWithTitle:@"Open App Management Settings"];
    if ([alert runModal] == NSAlertSecondButtonReturn) {
        [[NSWorkspace sharedWorkspace]
            openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles"]];
    }
}

/* ------------------------------------------------------------------ */


/*
 * ac_installed_inventory — the identity of everything installed on this Mac,
 * which is what decides whether a file still has an owner.
 *
 * Spotlight is the quick way to list applications but not a dependable one:
 * indexing can be switched off or incomplete, and an app it misses would have
 * its own files offered for deletion.  So the application folders are walked
 * as well and everything found is added, whether Spotlight knew of it or not;
 * a duplicate costs one extra name comparison per candidate and nothing else.
 * Apple's apps and AppCleaner's own stubs are included, because the question
 * here is who owns a file, not what the user might want to uninstall.
 *
 * Inputs:
 *   count — set to the number of records
 * Output:
 *   malloc'd array of app_info_t, freed by the caller with free(). NULL on
 *   failure, with count set to 0. Touches the filesystem, so call it off the
 *   main thread.
 */
static app_info_t *
ac_installed_inventory(int *count)
{
    int found = 0;
    app_info_t *spotlight = apps_discover(&found, 1, 1, APPS_SCOPE_ALL);
    NSArray<AcAppItem *> *walked = ac_scan_applications();
    app_info_t *merged = calloc((size_t)found + walked.count + 1, sizeof(app_info_t));
    int n = 0;

    *count = 0;
    if (merged == NULL) {
        apps_free(spotlight);
        return NULL;
    }
    for (int i = 0; i < found; i++) {
        merged[n++] = spotlight[i];
    }
    apps_free(spotlight);

    for (AcAppItem *item in walked) {
        snprintf(merged[n].path, sizeof(merged[n].path), "%s", item.path.fileSystemRepresentation);
        snprintf(merged[n].name, sizeof(merged[n].name), "%s", item.name.UTF8String ?: "");
        snprintf(merged[n].bundle_id, sizeof(merged[n].bundle_id), "%s", item.bundle_id.UTF8String ?: "");
        n++;
    }
    *count = n;
    return merged;
}

/*
 * ac_relative_age — how long ago something was last changed, as
 * "3 years ago".
 *
 * Inputs:
 *   when — a modification time, or 0 if unknown
 * Output:
 *   the phrase, or "" when the time is unknown. Uses a date formatter, so
 *   call it on the main thread.
 */
static NSString *
ac_relative_age(time_t when)
{
    static NSRelativeDateTimeFormatter *formatter;

    if (when <= 0) {
        return @"";
    }
    if (formatter == nil) {
        formatter = [NSRelativeDateTimeFormatter new];
        formatter.unitsStyle = NSRelativeDateTimeFormatterUnitsStyleFull;
    }
    return [formatter localizedStringForDate:[NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)when]
                             relativeToDate:[NSDate date]];
}

/*
 * ac_orphan_plans — turn an orphan scan's groups into review-panel plans.
 *
 * Nothing is ticked.  When an app is uninstalled the user has said what to
 * remove, so everything the scan found for it starts ticked; here the program
 * is guessing which absent app each file came from, and a wrong guess ticked
 * by default is exactly how a tool like this destroys someone's data.  The
 * heading checkbox is what makes taking a whole app one click instead.
 *
 * Inputs:
 *   list — a completed scan
 * Output:
 *   one plan per group, largest first; empty if the scan found nothing. Uses
 *   a date formatter, so call it on the main thread.
 */
static NSArray<AcPlan *> *
ac_orphan_plans(const orphan_list_t *list)
{
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray<AcPlan *> *plans = [NSMutableArray array];

    for (int i = 0; i < list->count; i++) {
        const orphan_group_t *group = &list->groups[i];
        AcPlan *plan = [AcPlan new];
        NSString *age = ac_relative_age(group->modified);

        plan.name = [fm stringWithFileSystemRepresentation:group->label length:strlen(group->label)] ?: @"Unnamed";
        plan.detail = [NSString stringWithFormat:@"%@%@%@ \u00b7 %@", ac_size_string(group->total_size),
                                                 age.length > 0 ? @" \u00b7 last changed " : @"", age,
                                                 group->confidence == ORPHAN_CONFIDENCE_STRONG
                                                     ? @"likely orphan" : @"possible orphan"];
        plan.entries = [NSMutableArray array];
        for (int j = 0; j < group->count; j++) {
            AcEntry *entry = [AcEntry new];

            entry.path = [fm stringWithFileSystemRepresentation:group->items[j].path
                                                         length:strlen(group->items[j].path)];
            if (entry.path == nil) {
                continue;
            }
            entry.size = group->items[j].size;
            entry.selected = NO;
            [plan.entries addObject:entry];
        }
        if (plan.entries.count > 0) {
            [plans addObject:plan];
        }
    }
    return plans;
}

/*
 * ac_confirm_orphans — show a finished orphan scan in the review panel.
 *
 * Inputs:
 *   plans   — one plan per attributed app, must not be empty
 *   dropped — how many groups Claude ruled out, mentioned so the user knows
 *             the list has been filtered rather than wondering what became of
 *             the rest
 * Output:
 *   YES if the user confirmed; the plans' entries are then cut down to the
 *   ticked ones. NO on Cancel or closing the panel.
 */
static BOOL
ac_confirm_orphans(NSArray<AcPlan *> *plans, NSUInteger dropped)
{
    NSMutableArray<NSView *> *icons = [NSMutableArray array];
    NSImage *glyph = [NSImage imageWithSystemSymbolName:@"folder.badge.questionmark"
                              accessibilityDescription:@"Orphan files"];
    NSUInteger items = 0;
    NSString *question;

    for (AcPlan *plan in plans) {
        items += plan.entries.count;
    }
    if (glyph != nil) {
        NSImageView *icon = [NSImageView imageViewWithImage:
            [glyph imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:48
                                                                                               weight:NSFontWeightLight]]];

        icon.editable = NO;
        icon.contentTintColor = NSColor.secondaryLabelColor;
        icon.imageScaling = NSImageScaleProportionallyUpOrDown;
        [icon.widthAnchor constraintEqualToConstant:AC_ORPHAN_ICON_SIDE].active = YES;
        [icon.heightAnchor constraintEqualToConstant:AC_ORPHAN_ICON_SIDE].active = YES;
        [icons addObject:icon];
    }
    question = [NSString stringWithFormat:@"%lu file%s left behind by %lu app%s that %s no longer installed.%@",
                                          (unsigned long)items, items == 1 ? "" : "s",
                                          (unsigned long)plans.count, plans.count == 1 ? "" : "s",
                                          plans.count == 1 ? "is" : "are",
                                          dropped > 0
                                              ? [NSString stringWithFormat:@"\nClaude ruled out %lu more.",
                                                                           (unsigned long)dropped]
                                              : @""];
    return ac_review_panel(plans, icons, @"Orphan Files", question, nil,
                           @"Move to Trash", AC_ORPHAN_LIST_HEIGHT, ac_orphan_width_key, nil);
}

/*
 * ac_dropped_apps — the deletable .app paths on a drag pasteboard.
 *
 * Inputs:
 *   pb — drag pasteboard
 * Output:
 *   array of paths accepted by ac_is_candidate_app(), possibly empty.
 */
static NSArray<NSString *> *
ac_dropped_apps(NSPasteboard *pb)
{
    NSArray<NSURL *> *urls = [pb readObjectsForClasses:@[ NSURL.class ]
                                               options:@{ NSPasteboardURLReadingFileURLsOnlyKey : @YES }];
    NSMutableArray<NSString *> *paths = [NSMutableArray array];

    for (NSURL *url in urls) {
        if (ac_is_candidate_app(url.path) && ![paths containsObject:url.path]) {
            [paths addObject:url.path];
        }
    }
    return paths;
}

@interface AcDropView : NSView
@property (copy) void (^on_drop)(NSArray<NSString *> *paths);
@end

@implementation AcDropView {
    BOOL _highlight;
}

/*
 * initWithFrame: — build the trash glyph and label, centered in the view,
 * and register for file drops.
 *
 * Inputs:
 *   frame — initial frame
 * Output:
 *   the initialized view.
 */
- (instancetype)
initWithFrame:(NSRect)frame
{
    self = [super initWithFrame:frame];
    if (self == nil) {
        return nil;
    }

    NSImage *glyph = [NSImage imageWithSystemSymbolName:@"trash" accessibilityDescription:@"Trash"];
    glyph = [glyph imageWithSymbolConfiguration:[NSImageSymbolConfiguration
                                                    configurationWithPointSize:34
                                                                        weight:NSFontWeightLight]];
    NSImageView *icon = [NSImageView imageViewWithImage:glyph];
    icon.editable = NO;
    icon.contentTintColor = NSColor.secondaryLabelColor;

    NSTextField *label = [NSTextField wrappingLabelWithString:@"Drop .app files here to uninstall."];
    label.font = [NSFont systemFontOfSize:13];
    label.preferredMaxLayoutWidth = 150;
    label.textColor = NSColor.secondaryLabelColor;
    label.alignment = NSTextAlignmentCenter;

    NSStackView *stack = [NSStackView stackViewWithViews:@[ icon, label ]];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeCenterX;
    stack.spacing = 14;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [stack.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
    ]];

    [self registerForDraggedTypes:@[ NSPasteboardTypeFileURL ]];
    return self;
}

/*
 * drawRect: — draw the dotted dropzone outline, tinted while a drag is over it.
 *
 * Inputs:
 *   dirty — region needing redraw (unused; the outline is cheap)
 */
- (void)
drawRect:(NSRect)dirty
{
    (void)dirty;
    CGFloat dash[2] = { 3, 4 };
    NSBezierPath *outline = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds, 8, 8)
                                                            xRadius:10
                                                            yRadius:10];

    if (_highlight) {
        [[NSColor.controlAccentColor colorWithAlphaComponent:0.15] setFill];
        [outline fill];
    }
    outline.lineWidth = 2;
    outline.lineCapStyle = NSLineCapStyleRound;
    [outline setLineDash:dash count:2 phase:0];
    [(_highlight ? NSColor.controlAccentColor : NSColor.tertiaryLabelColor) setStroke];
    [outline stroke];
}

/*
 * set_highlight: — turn the drag-over tint on or off.
 *
 * Inputs:
 *   on — YES while a droppable drag is inside the view
 */
- (void)
set_highlight:(BOOL)on
{
    _highlight = on;
    [self setNeedsDisplay:YES];
}

/*
 * draggingEntered: — accept drags that carry at least one .app bundle.
 *
 * Inputs:
 *   sender — the drag
 * Output:
 *   NSDragOperationGeneric if there is an app to delete, else none.
 */
- (NSDragOperation)
draggingEntered:(id<NSDraggingInfo>)sender
{
    if (ac_dropped_apps(sender.draggingPasteboard).count == 0) {
        return NSDragOperationNone;
    }
    [self set_highlight:YES];
    return NSDragOperationGeneric;
}

/*
 * draggingExited: — drop the drag-over tint.
 *
 * Inputs:
 *   sender — the drag
 */
- (void)
draggingExited:(id<NSDraggingInfo>)sender
{
    (void)sender;
    [self set_highlight:NO];
}

/*
 * performDragOperation: — hand the dropped apps to on_drop. The callback runs
 * on the next run-loop turn so the alert does not block the drag session.
 *
 * Inputs:
 *   sender — the drag
 * Output:
 *   YES if any app was dropped.
 */
- (BOOL)
performDragOperation:(id<NSDraggingInfo>)sender
{
    NSArray<NSString *> *paths = ac_dropped_apps(sender.draggingPasteboard);

    [self set_highlight:NO];
    if (paths.count == 0) {
        return NO;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        self.on_drop(paths);
    });
    return YES;
}

@end

/* ------------------------------------------------------------------ */

@interface AcAppTable : NSTableView
@end

@implementation AcAppTable

/*
 * mouseDown: — select the row under a plain left click at once, then let
 * NSTableView handle the click as usual. Rows already selected, modifier
 * clicks and presses on a button inside a row are left alone.
 *
 * Inputs:
 *   event — the mouse-down event
 */
- (void)
mouseDown:(NSEvent *)event
{
    NSEventModifierFlags mods = event.modifierFlags & (NSEventModifierFlagCommand |
                                                       NSEventModifierFlagShift |
                                                       NSEventModifierFlagControl);
    NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    NSInteger row = [self rowAtPoint:point];
    NSView *hit = [self hitTest:[self.superview convertPoint:event.locationInWindow fromView:nil]];

    while (hit != nil && hit != self && ![hit isKindOfClass:NSButton.class]) {
        hit = hit.superview;
    }
    if (mods == 0 && event.clickCount == 1 && row >= 0 && ![self isRowSelected:row] &&
        ![hit isKindOfClass:NSButton.class]) {
        [self selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] byExtendingSelection:NO];
    }
    [super mouseDown:event];
}

@end

@interface AcHoverButton : NSButton
- (void)show_hover:(BOOL)on;
@end

@implementation AcHoverButton {
    BOOL _hover;
}

/*
 * initWithFrame: — make a borderless, layer-backed button that shows a
 * rounded highlight square while the mouse is over it, like a toolbar button.
 *
 * Inputs:
 *   frame — initial frame
 * Output:
 *   the initialized button.
 */
- (instancetype)
initWithFrame:(NSRect)frame
{
    self = [super initWithFrame:frame];
    if (self == nil) {
        return nil;
    }
    self.bordered = NO;
    self.imagePosition = NSImageOnly;
    self.wantsLayer = YES;
    self.layer.cornerRadius = 6;
    [self addTrackingArea:[[NSTrackingArea alloc]
                              initWithRect:NSZeroRect
                                   options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow |
                                           NSTrackingInVisibleRect
                                     owner:self
                                  userInfo:nil]];
    return self;
}

/*
 * show_hover: — paint or clear the highlight square.
 *
 * Inputs:
 *   on — YES while the mouse is inside the button
 */
- (void)
show_hover:(BOOL)on
{
    _hover = on;
    [self.effectiveAppearance performAsCurrentDrawingAppearance:^{
        self.layer.backgroundColor = (on ? [NSColor.labelColor colorWithAlphaComponent:0.14] : NSColor.clearColor).CGColor;
    }];
}

/*
 * mouseEntered: — start the highlight.
 *
 * Inputs:
 *   event — the tracking-area event (unused)
 */
- (void)
mouseEntered:(NSEvent *)event
{
    (void)event;
    [self show_hover:YES];
}

/*
 * mouseExited: — end the highlight.
 *
 * Inputs:
 *   event — the tracking-area event (unused)
 */
- (void)
mouseExited:(NSEvent *)event
{
    (void)event;
    [self show_hover:NO];
}

/*
 * viewDidChangeEffectiveAppearance — repaint the highlight for light/dark
 * switches while the mouse is over the button.
 */
- (void)
viewDidChangeEffectiveAppearance
{
    [super viewDidChangeEffectiveAppearance];
    [self show_hover:_hover];
}

@end

@interface AcAppCell : NSTableCellView
@property (strong, readonly) AcHoverButton *trash_button;
@property (strong, readonly) NSTextField *path_field;
@end

@implementation AcAppCell

/*
 * init — build the row: app icon, name with its path underneath, and a
 * trash button on the right.
 *
 * Output:
 *   the initialized cell.
 */
- (instancetype)
init
{
    self = [super initWithFrame:NSZeroRect];
    if (self == nil) {
        return nil;
    }

    NSImageView *icon = [NSImageView new];
    icon.editable = NO;
    icon.imageScaling = NSImageScaleProportionallyUpOrDown;
    NSTextField *name = [NSTextField labelWithString:@""];
    name.font = [NSFont systemFontOfSize:13];
    name.lineBreakMode = NSLineBreakByTruncatingTail;
    _path_field = [NSTextField labelWithString:@""];
    _path_field.font = [NSFont systemFontOfSize:11];
    _path_field.textColor = NSColor.secondaryLabelColor;
    _path_field.lineBreakMode = NSLineBreakByTruncatingMiddle;
    NSStackView *text = [NSStackView stackViewWithViews:@[ name, _path_field ]];
    text.orientation = NSUserInterfaceLayoutOrientationVertical;
    text.alignment = NSLayoutAttributeLeading;
    text.spacing = 2;
    NSImage *glyph = [NSImage imageWithSystemSymbolName:@"trash" accessibilityDescription:@"Delete"];
    _trash_button = [AcHoverButton new];
    _trash_button.image = glyph;
    _trash_button.contentTintColor = NSColor.secondaryLabelColor;
    _trash_button.toolTip = @"Delete this app";

    for (NSView *view in @[ icon, text, _trash_button ]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:view];
    }
    self.imageView = icon;
    self.textField = name;
    for (NSTextField *field in @[ name, _path_field ]) {
        [field setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                        forOrientation:NSLayoutConstraintOrientationHorizontal];
    }

    [NSLayoutConstraint activateConstraints:@[
        [icon.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:12],
        [icon.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [icon.widthAnchor constraintEqualToConstant:AC_ICON_SIDE],
        [icon.heightAnchor constraintEqualToConstant:AC_ICON_SIDE],
        [_trash_button.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-12],
        [_trash_button.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_trash_button.widthAnchor constraintEqualToConstant:28],
        [_trash_button.heightAnchor constraintEqualToConstant:28],
        [text.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:10],
        [text.trailingAnchor constraintEqualToAnchor:_trash_button.leadingAnchor constant:-8],
        [text.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
    ]];
    return self;
}

/*
 * prepareForReuse — clear a hover highlight left on the trash button, since
 * the mouse-exited event never arrives for a row that scrolled away.
 */
- (void)
prepareForReuse
{
    [super prepareForReuse];
    [_trash_button show_hover:NO];
}

@end

/* ------------------------------------------------------------------ */

@interface AcController : NSObject <NSApplicationDelegate, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate>
@end

@implementation AcController {
    NSWindow *_window;
    AcDropView *_dropzone;
    NSScrollView *_list_scroll;
    AcAppTable *_table;
    NSMenuItem *_list_mode_item;
    NSPanel *_scan_sheet;
    ac_scan_monitor *_scan_monitor;
    NSTimer *_ai_clock;      /* ticks the progress line while Claude works */
    NSDate *_ai_started;
    NSUInteger _ai_done;     /* groups judged so far */
    NSUInteger _ai_total;
    NSMenu *_sensitivity_menu;
    int _sensitivity;
    NSArray<AcAppItem *> *_items;
    NSSize _list_size;
    BOOL _list_mode;
    BOOL _busy;
    NSUInteger _generation;
}

/*
 * delete_paths: — scan what the given apps own off the main thread, ask the
 * user to confirm the full list, then delete it off the main thread too;
 * report any failures and refresh the list afterwards.
 *
 * Inputs:
 *   paths — app bundle paths to delete, must not be empty
 */
- (void)
delete_paths:(NSArray<NSString *> *)paths
{
    if (_busy) {
        return;
    }
    _busy = YES;
    _window.title = @"Scanning…";
    int sensitivity = _sensitivity;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableArray<AcPlan *> *plans = [NSMutableArray array];
        int count = 0;
        app_info_t *installed = ac_installed_inventory(&count);

        for (NSString *path in paths) {
            [plans addObject:ac_build_plan(path, installed, count, sensitivity)];
        }
        free(installed);
        dispatch_async(dispatch_get_main_queue(), ^{
            BOOL leave_stub = NO;

            self->_window.title = @"AppCleaner";
            if (!ac_confirm_delete(plans, sensitivity, &leave_stub)) {
                self->_busy = NO;
                return;
            }
            [self delete_plans:plans leave_stub:leave_stub];
        });
    });
}

/*
 * delete_plans:leave_stub: — move every entry of the confirmed plans to the Trash. Each
 * item is first moved as the current user, in the background; those that
 * cannot be (owned by root: an app installed by an administrator, its package
 * receipt) are moved together after one administrator password prompt.
 * With leave_stub, a stub then takes the place of each app bundle that was
 * ticked and is gone.  Whatever is still in place afterwards, and any stub
 * that could not be made, is reported, then the list refreshes.
 *
 * Inputs:
 *   plans      — confirmed plans, bundle first in each
 *   leave_stub — whether to put a stub where each deleted bundle was
 */
- (void)
delete_plans:(NSArray<AcPlan *> *)plans leave_stub:(BOOL)leave_stub
{
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableArray<NSString *> *protected_paths = [NSMutableArray array];

        for (AcPlan *plan in plans) {
            for (AcEntry *entry in plan.entries) {
                if (!ac_trash_path(entry.path)) {
                    [protected_paths addObject:entry.path];
                }
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            NSMutableArray<NSString *> *left = [NSMutableArray array];
            NSString *detail = protected_paths.count > 0 ? ac_admin_trash(protected_paths) : nil;

            for (NSString *path in protected_paths) {
                if ([[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil] != nil) {
                    [left addObject:path];
                }
            }
            if (!leave_stub) {
                [self finish_delete:left detail:detail ?: @"" stub_failures:@[]];
                return;
            }
            [self leave_stubs:plans then:^(NSArray<NSString *> *stub_failures) {
                [self finish_delete:left detail:detail ?: @"" stub_failures:stub_failures];
            }];
        });
    });
}

/*
 * leave_stubs:then: — put a stub where each ticked app bundle of the plans
 * was, off the main thread (making its icon runs sips and iconutil).  A
 * bundle still in place gets none: the stub would have to replace a real app.
 *
 * Inputs:
 *   plans — confirmed plans; those whose bundle was not ticked are skipped
 *   done  — called on the main queue with the paths where no stub could be
 *           made (the bundle still there, or a folder that cannot be written)
 */
- (void)
leave_stubs:(NSArray<AcPlan *> *)plans then:(void (^)(NSArray<NSString *> *stub_failures))done
{
    NSString *icon = [[NSBundle mainBundle] pathForResource:@"stub_icon" ofType:@"png"];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableArray<NSString *> *failures = [NSMutableArray array];

        for (AcPlan *plan in plans) {
            stub_identity_t identity = plan.stub_identity;

            if (plan.bundle_path == nil || ![plan.entries.firstObject.path isEqualToString:plan.bundle_path]) {
                continue;
            }
            if ([[NSFileManager defaultManager] attributesOfItemAtPath:plan.bundle_path error:nil] != nil ||
                stub_create(plan.bundle_path.fileSystemRepresentation, &identity, icon.fileSystemRepresentation) != 0) {
                [failures addObject:plan.bundle_path];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            done(failures);
        });
    });
}

/*
 * finish_delete:detail:stub_failures: — end a delete run: report what could
 * not be moved and where no stub could be left, then refresh the list.
 *
 * Inputs:
 *   failed        — items still in place; may be empty
 *   detail        — why the administrator move failed, shown with the failures
 *   stub_failures — app paths that were to get a stub and did not; may be empty
 */
- (void)
finish_delete:(NSArray<NSString *> *)failed detail:(NSString *)detail stub_failures:(NSArray<NSString *> *)stub_failures
{
    _busy = NO;
    if (failed.count > 0) {
        ac_report_failures(failed, detail);
    }
    if (stub_failures.count > 0) {
        ac_show_message(NSAlertStyleWarning,
                        [NSString stringWithFormat:@"Could not leave a stub .app at %lu place%s:",
                                                   (unsigned long)stub_failures.count,
                                                   stub_failures.count == 1 ? "" : "s"],
                        [[stub_failures componentsJoinedByString:@"\n"] stringByAppendingString:
                            @"\n\nEither the app is still there, or AppCleaner may not write to its folder."]);
    }
    [self reload_apps];
}

/*
 * begin_scan_sheet — put a progress sheet on the main window for the duration
 * of an orphan scan: a spinner, the path being looked at, and Cancel.  A
 * sheet rather than a panel because the scan walks the whole of the user's
 * Library and there is nothing useful to do in the main window until it ends.
 */
- (void)
begin_scan_sheet
{
    NSTextField *heading = [NSTextField labelWithString:@"Looking for orphan files\u2026"];
    NSTextField *status = [NSTextField labelWithString:@""];
    NSProgressIndicator *spinner = [NSProgressIndicator new];
    NSButton *cancel = [NSButton buttonWithTitle:@"Cancel" target:_scan_monitor action:@selector(cancel:)];
    NSStackView *stack;
    NSView *root = [NSView new];

    heading.font = [NSFont boldSystemFontOfSize:13];
    status.font = [NSFont systemFontOfSize:11];
    status.textColor = NSColor.secondaryLabelColor;
    /*
     * The path changes several times a second; truncating it in a field of
     * fixed width keeps the sheet from resizing under the user's cursor.
     */
    status.lineBreakMode = NSLineBreakByTruncatingMiddle;
    [status setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                    forOrientation:NSLayoutConstraintOrientationHorizontal];
    _scan_monitor.status = status;
    spinner.style = NSProgressIndicatorStyleBar;
    spinner.indeterminate = YES;
    cancel.keyEquivalent = @"\033";

    stack = [NSStackView stackViewWithViews:@[ heading, spinner, status, cancel ]];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeCenterX;
    stack.spacing = 12;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.widthAnchor constraintEqualToConstant:AC_PROGRESS_WIDTH],
        [spinner.widthAnchor constraintEqualToAnchor:stack.widthAnchor],
        [status.widthAnchor constraintEqualToAnchor:stack.widthAnchor],
        [stack.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:20],
        [stack.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-20],
        [stack.topAnchor constraintEqualToAnchor:root.topAnchor constant:20],
        [stack.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-20],
    ]];

    _scan_sheet = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, AC_PROGRESS_WIDTH + 40, 120)
                                             styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskUtilityWindow
                                               backing:NSBackingStoreBuffered
                                                 defer:NO];
    _scan_sheet.releasedWhenClosed = NO;
    _scan_sheet.contentView = root;
    [_scan_sheet setContentSize:root.fittingSize];
    [spinner startAnimation:nil];
    [_window beginSheet:_scan_sheet completionHandler:nil];
}

/*
 * end_scan_sheet — take the progress sheet down.
 */
- (void)
end_scan_sheet
{
    if (_scan_sheet != nil) {
        [_window endSheet:_scan_sheet];
        _scan_sheet = nil;
    }
    _scan_monitor = nil;
}

/*
 * scan_orphans: — AppCleaner > Scan for Orphan Files: search the disk for
 * support files that no installed app owns, then show them in the review
 * panel.  The search and the sizing of what it finds happen on a background
 * queue, with a sheet showing where it has reached.
 *
 * Inputs:
 *   sender — the menu item (unused)
 */
- (void)
scan_orphans:(id)sender
{
    int sensitivity = _sensitivity;

    (void)sender;
    if (_busy) {
        return;
    }
    _busy = YES;
    _scan_monitor = [ac_scan_monitor new];
    [self begin_scan_sheet];

    ac_scan_monitor *monitor = _scan_monitor;

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        int app_count = 0;
        app_info_t *apps = ac_installed_inventory(&app_count);
        /*
         * With no usable list of installed apps every file on the disk looks
         * unowned, so the scan is not run at all rather than offering to
         * delete the user's Library.
         */
        orphan_list_t *found = app_count >= AC_ORPHAN_MIN_APPS
            ? orphan_scan(apps, app_count, sensitivity, ac_scan_progress, (__bridge void *)monitor)
            : NULL;

        free(apps);
        dispatch_async(dispatch_get_main_queue(), ^{
            [self finish_orphan_scan:found apps:app_count];
        });
    });
}

/*
 * finish_orphan_scan:apps: — take the sheet down and act on what the scan
 * found: nothing, a failure, or a list to review and delete.
 *
 * Inputs:
 *   found — the scan's result, freed here; NULL if the scan did not run
 *   apps  — how many installed apps the scan was given
 */
- (void)
finish_orphan_scan:(orphan_list_t *)found apps:(int)apps
{
    BOOL cancelled = _scan_monitor.cancelled;
    NSArray<AcPlan *> *plans = found != NULL ? ac_orphan_plans(found) : @[];

    orphan_free(found);
    if (cancelled) {
        [self end_scan_sheet];
        _busy = NO;
        return;
    }
    if (apps < AC_ORPHAN_MIN_APPS) {
        [self end_scan_sheet];
        _busy = NO;
        ac_show_message(NSAlertStyleCritical, @"Could not list the installed applications.",
                        @"AppCleaner found almost no applications on this Mac, so it cannot tell which files "
                         "are orphans and has not scanned. This usually means Spotlight indexing is turned "
                         "off or still rebuilding: check System Settings > Spotlight, then try again.");
        return;
    }
    if (plans.count == 0) {
        [self end_scan_sheet];
        _busy = NO;
        [self report_nothing_found];
        return;
    }
    [self review_with_claude:plans];
}

/*
 * tick_ai_clock: — rewrite the progress line once a second.
 *
 * Claude Code prints nothing until a request of its own finishes, so between
 * batches there is no news at all. A running clock is what tells the user the
 * wait is a wait and not a hang — the complaint that "a few minutes" answers
 * nothing when it has been longer than that.
 *
 * Inputs:
 *   timer — the repeating timer (unused)
 */
- (void)
tick_ai_clock:(NSTimer *)timer
{
    NSInteger seconds = (NSInteger)(-_ai_started.timeIntervalSinceNow);

    (void)timer;
    _scan_monitor.status.stringValue = [NSString stringWithFormat:
        @"Claude has answered for %lu of %lu group%s\u2026  %ld:%02ld",
        (unsigned long)_ai_done, (unsigned long)_ai_total, _ai_total == 1 ? "" : "s",
        (long)(seconds / 60), (long)(seconds % 60)];
}

/*
 * review_with_claude: — put what the scan found to Claude Code before any of
 * it is shown.
 *
 * The scan matches on filenames alone, which is enough to find candidates and
 * not enough to judge them: it cannot tell a dead app's preferences from a
 * live tool's credentials. Claude reads the same list and says, for each
 * group, which application it came from and whether it really is abandoned.
 * Groups it rejects are dropped outright rather than shown with a warning —
 * a list the user has to second-guess is worse than a shorter list.
 *
 * The sheet stays up throughout, so nothing is shown until the whole list has
 * been through this.
 *
 * Inputs:
 *   plans — the scan's groups, largest first, at least one
 */
- (void)
review_with_claude:(NSArray<AcPlan *> *)plans
{
    ac_scan_monitor *monitor = _scan_monitor;
    NSUInteger total = MIN(plans.count, (NSUInteger)AC_AI_MAX_GROUPS);

    _ai_done = 0;
    _ai_total = total;
    _ai_started = [NSDate date];
    _ai_clock = [NSTimer scheduledTimerWithTimeInterval:1.0 target:self
                                               selector:@selector(tick_ai_clock:)
                                               userInfo:nil repeats:YES];
    [self tick_ai_clock:nil];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableDictionary<NSNumber *, NSDictionary *> *verdicts = [NSMutableDictionary dictionary];
        NSString *reason = nil;

        /*
         * In batches, and the panel held back until every batch is in. One
         * request for the lot would be a single silent wait of several
         * minutes: Claude Code writes nothing until its turn ends, even asked
         * to stream, so there is no way to count a bulk answer as it is
         * written. A batch answers in well under a minute, which is what lets
         * the sheet say how many groups have been judged so far.
         */
        for (NSUInteger start = 0; start < total; start += AC_AI_BATCH) {
            NSRange batch = NSMakeRange(start, MIN((NSUInteger)AC_AI_BATCH, total - start));
            NSDictionary<NSNumber *, NSDictionary *> *answer =
                ac_ai_review(plans, batch, monitor, &reason);

            if (monitor.cancelled || answer == nil) {
                /* Keep what earlier batches gave; the rest go unjudged. A
                 * cancelled review ends in claude_finished too, which takes
                 * the sheet down. */
                break;
            }
            [verdicts addEntriesFromDictionary:answer];
            reason = nil;

            NSUInteger done = NSMaxRange(batch);

            dispatch_async(dispatch_get_main_queue(), ^{
                self->_ai_done = done;
                [self tick_ai_clock:nil];
            });
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            [self claude_finished:verdicts.count > 0 ? verdicts : nil plans:plans reason:reason];
        });
    });
}

/*
 * claude_finished:plans:reason: — apply Claude's reading and show what is
 * left.
 *
 * Inputs:
 *   verdicts — group index to its note and verdict, or nil if the request failed
 *   plans    — the scan's groups
 *   reason   — why the request failed, when it did
 */
- (void)
claude_finished:(NSDictionary<NSNumber *, NSDictionary *> *)verdicts
          plans:(NSArray<AcPlan *> *)plans
         reason:(NSString *)reason
{
    BOOL cancelled = _scan_monitor.cancelled;
    NSMutableArray<AcPlan *> *kept = [NSMutableArray array];
    NSUInteger dropped = 0;

    [_ai_clock invalidate];
    _ai_clock = nil;
    [self end_scan_sheet];
    _busy = NO;
    if (cancelled) {
        return;
    }

    for (NSUInteger i = 0; i < plans.count; i++) {
        NSDictionary *verdict = verdicts[@(i)];

        /* No verdict means Claude did not reach this group; the scan's own
         * finding stands, without a note. */
        if (verdict != nil && ![verdict[@"orphan"] boolValue]) {
            dropped++;
            continue;
        }
        plans[i].note = verdict[@"note"];
        [kept addObject:plans[i]];
    }

    if (reason.length > 0) {
        /*
         * Claude could not be reached, or stopped partway. Whatever it did
         * judge still stands and the rest is shown unfiltered, with the
         * reason said plainly — better than throwing away a scan that took
         * minutes.
         */
        ac_show_message(NSAlertStyleWarning,
                        verdicts.count > 0 ? @"Claude reviewed only part of the scan."
                                           : @"Showing the scan without Claude's review.",
                        reason);
    }
    if (kept.count == 0) {
        [self report_nothing_found];
        return;
    }
    if (ac_confirm_orphans(kept, dropped)) {
        _busy = YES;
        [self delete_plans:kept leave_stub:NO];
    }
}

/*
 * report_nothing_found — the one message for a scan that came to nothing,
 * whether it found nothing or Claude rejected everything it found.
 */
- (void)
report_nothing_found
{
    ac_show_message(NSAlertStyleInformational, @"No orphan files found.",
                    @"Every support file AppCleaner looked at belongs to an application or a command-line "
                     "program that is still installed.");
}

/*
 * reload_apps — rescan the application folders in the background and show
 * the result unless a newer reload has started meanwhile.
 */
- (void)
reload_apps
{
    NSUInteger generation = ++_generation;

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray<AcAppItem *> *found = ac_scan_applications();

        dispatch_async(dispatch_get_main_queue(), ^{
            if (generation != self->_generation) {
                return;
            }
            self->_items = found;
            [self->_table reloadData];
        });
    });
}

/*
 * trash_clicked: — action of a row's trash button; starts the same delete
 * flow as dropping that app on the dropzone.
 *
 * Inputs:
 *   sender — the clicked button
 */
- (void)
trash_clicked:(NSButton *)sender
{
    NSInteger row = [_table rowForView:sender];

    if (row >= 0 && (NSUInteger)row < _items.count) {
        [self delete_paths:@[ _items[(NSUInteger)row].path ]];
    }
}

/*
 * delete_selected: — context-menu action; starts the delete flow for every
 * selected row.
 *
 * Inputs:
 *   sender — the menu item (unused)
 */
- (void)
delete_selected:(id)sender
{
    NSMutableArray<NSString *> *paths = [NSMutableArray array];

    (void)sender;
    [_table.selectedRowIndexes enumerateIndexesUsingBlock:^(NSUInteger row, BOOL *stop) {
        (void)stop;
        if (row < self->_items.count) {
            [paths addObject:self->_items[row].path];
        }
    }];
    if (paths.count > 0) {
        [self delete_paths:paths];
    }
}

/*
 * menuNeedsUpdate: — build the row context menu just before it opens. A
 * right-click on an unselected row selects that row first, as in Finder; a
 * right-click inside the selection acts on the whole selection.
 *
 * Inputs:
 *   menu — the table's context menu
 */
- (void)
menuNeedsUpdate:(NSMenu *)menu
{
    NSInteger clicked = _table.clickedRow;
    NSUInteger count;
    NSMenuItem *item;

    [menu removeAllItems];
    if (clicked < 0) {
        return;
    }
    if (![_table isRowSelected:clicked]) {
        [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)clicked] byExtendingSelection:NO];
    }
    count = _table.selectedRowIndexes.count;
    item = [menu addItemWithTitle:count > 1 ? @"Delete Selected Apps" : @"Delete App"
                           action:@selector(delete_selected:)
                    keyEquivalent:@""];
    item.target = self;
}

/*
 * apply_list_mode: — show the dropzone or the list, resizing the window to
 * match while keeping its top-left corner in place.
 *
 * Inputs:
 *   list — YES for list mode, NO for dropzone mode
 */
- (void)
apply_list_mode:(BOOL)list
{
    NSRect old_frame = _window.frame;
    NSSize content = list ? _list_size : NSMakeSize(AC_DROPZONE_SIDE, AC_DROPZONE_SIDE);
    NSRect frame;

    if (_list_mode && !list) {
        _list_size = _window.contentView.frame.size;
        content = NSMakeSize(AC_DROPZONE_SIDE, AC_DROPZONE_SIDE);
    }
    _list_mode = list;
    _dropzone.hidden = list;
    _list_scroll.hidden = !list;
    _list_mode_item.state = list ? NSControlStateValueOn : NSControlStateValueOff;
    [[NSUserDefaults standardUserDefaults] setBool:list forKey:ac_list_mode_key];

    if (list) {
        _window.styleMask |= NSWindowStyleMaskResizable;
        _window.contentMinSize = NSMakeSize(AC_LIST_MIN_WIDTH, AC_LIST_MIN_HEIGHT);
        _window.contentMaxSize = NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX);
    } else {
        _window.contentMinSize = content;
        _window.contentMaxSize = content;
        _window.styleMask &= ~NSWindowStyleMaskResizable;
    }

    frame = [_window frameRectForContentRect:NSMakeRect(0, 0, content.width, content.height)];
    frame.origin = NSMakePoint(old_frame.origin.x, NSMaxY(old_frame) - frame.size.height);
    [_window setFrame:frame display:YES animate:_window.isVisible];
    if (list) {
        [_table sizeLastColumnToFit];
        [self reload_apps];
    }
}

/*
 * show_about: — App menu > About action.
 *
 * Inputs:
 *   sender — the menu item (unused)
 */
- (void)
show_about:(id)sender
{
    (void)sender;
    ac_show_about();
}

/*
 * set_sensitivity: — View > Match Sensitivity menu action; remembers the
 * choice and moves the checkmark.
 *
 * Inputs:
 *   sender — the chosen menu item; its tag is the SCAN_SENSITIVITY_* value
 */
- (void)
set_sensitivity:(NSMenuItem *)sender
{
    _sensitivity = (int)sender.tag;
    [[NSUserDefaults standardUserDefaults] setInteger:_sensitivity forKey:ac_sensitivity_key];
    for (NSMenuItem *item in _sensitivity_menu.itemArray) {
        item.state = item.tag == _sensitivity ? NSControlStateValueOn : NSControlStateValueOff;
    }
}

/*
 * toggle_list_mode: — View > List Mode menu action.
 *
 * Inputs:
 *   sender — the menu item (unused)
 */
- (void)
toggle_list_mode:(id)sender
{
    (void)sender;
    [self apply_list_mode:!_list_mode];
}

/*
 * build_menu — create the main menu: app, View and Window menus.
 */
- (void)
build_menu
{
    NSString *app_name = NSProcessInfo.processInfo.processName;
    NSMenu *bar = [NSMenu new];
    NSMenu *app_menu = [NSMenu new];
    NSMenu *view_menu = [[NSMenu alloc] initWithTitle:@"View"];
    NSMenu *window_menu = [[NSMenu alloc] initWithTitle:@"Window"];
    NSMenuItem *item;

    item = [app_menu addItemWithTitle:[@"About " stringByAppendingString:app_name]
                               action:@selector(show_about:)
                        keyEquivalent:@""];
    item.target = self;
    [app_menu addItem:NSMenuItem.separatorItem];
    item = [app_menu addItemWithTitle:@"Scan for Orphan Files\u2026"
                               action:@selector(scan_orphans:)
                        keyEquivalent:@"s"];
    item.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
    item.target = self;
    [app_menu addItem:NSMenuItem.separatorItem];
    [app_menu addItemWithTitle:[@"Hide " stringByAppendingString:app_name]
                        action:@selector(hide:)
                 keyEquivalent:@"h"];
    item = [app_menu addItemWithTitle:@"Hide Others"
                               action:@selector(hideOtherApplications:)
                        keyEquivalent:@"h"];
    item.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagOption;
    [app_menu addItemWithTitle:@"Show All" action:@selector(unhideAllApplications:) keyEquivalent:@""];
    [app_menu addItem:NSMenuItem.separatorItem];
    [app_menu addItemWithTitle:[@"Quit " stringByAppendingString:app_name]
                        action:@selector(terminate:)
                 keyEquivalent:@"q"];

    _list_mode_item = [view_menu addItemWithTitle:@"List Mode"
                                           action:@selector(toggle_list_mode:)
                                    keyEquivalent:@"l"];
    _list_mode_item.target = self;

    _sensitivity_menu = [[NSMenu alloc] initWithTitle:@"Match Sensitivity"];
    for (size_t i = 0; i < sizeof(ac_sensitivities) / sizeof(ac_sensitivities[0]); i++) {
        item = [_sensitivity_menu addItemWithTitle:ac_sensitivities[i].title
                                            action:@selector(set_sensitivity:)
                                     keyEquivalent:@""];
        item.target = self;
        item.tag = ac_sensitivities[i].level;
        item.state = item.tag == _sensitivity ? NSControlStateValueOn : NSControlStateValueOff;
    }
    [view_menu addItem:NSMenuItem.separatorItem];
    item = [view_menu addItemWithTitle:@"Match Sensitivity" action:nil keyEquivalent:@""];
    [view_menu setSubmenu:_sensitivity_menu forItem:item];

    [window_menu addItemWithTitle:@"Minimize" action:@selector(performMiniaturize:) keyEquivalent:@"m"];
    [window_menu addItemWithTitle:@"Close" action:@selector(performClose:) keyEquivalent:@"w"];

    for (NSMenu *menu in @[ app_menu, view_menu, window_menu ]) {
        item = [bar addItemWithTitle:menu.title action:nil keyEquivalent:@""];
        [bar setSubmenu:menu forItem:item];
    }
    NSApp.mainMenu = bar;
    NSApp.windowsMenu = window_menu;
}

/*
 * build_window — create the standard-titlebar window with the dropzone and
 * the (initially hidden) app list as siblings in one content view.
 */
- (void)
build_window
{
    NSRect bounds = NSMakeRect(0, 0, AC_DROPZONE_SIDE, AC_DROPZONE_SIDE);
    NSView *content = [[NSView alloc] initWithFrame:bounds];
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"app"];

    _list_size = NSMakeSize(AC_LIST_WIDTH, AC_LIST_HEIGHT);

    _dropzone = [[AcDropView alloc] initWithFrame:bounds];
    _dropzone.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    __weak AcController *weak_self = self;
    _dropzone.on_drop = ^(NSArray<NSString *> *paths) {
        [weak_self delete_paths:paths];
    };

    _table = [[AcAppTable alloc] initWithFrame:bounds];
    [_table addTableColumn:column];
    column.resizingMask = NSTableColumnAutoresizingMask;
    _table.headerView = nil;
    _table.rowHeight = AC_ROW_HEIGHT;
    _table.style = NSTableViewStyleFullWidth;
    _table.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
    _table.allowsMultipleSelection = YES;
    _table.menu = [NSMenu new];
    _table.menu.delegate = self;
    _table.dataSource = self;
    _table.delegate = self;

    _list_scroll = [[NSScrollView alloc] initWithFrame:bounds];
    _list_scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _list_scroll.hasVerticalScroller = YES;
    _list_scroll.documentView = _table;
    _list_scroll.hidden = YES;

    [content addSubview:_dropzone];
    [content addSubview:_list_scroll];

    _window = [[NSWindow alloc] initWithContentRect:bounds
                                          styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                    NSWindowStyleMaskMiniaturizable
                                            backing:NSBackingStoreBuffered
                                              defer:NO];
    _window.title = @"AppCleaner";
    _window.releasedWhenClosed = NO;
    _window.contentView = content;
    _window.contentMinSize = bounds.size;
    _window.contentMaxSize = bounds.size;
}

/*
 * applicationDidFinishLaunching: — build the UI, restore the saved mode
 * (list mode when none is saved yet) and match sensitivity (deep), and show
 * the window.
 *
 * Inputs:
 *   note — launch notification (unused)
 */
- (void)
applicationDidFinishLaunching:(NSNotification *)note
{
    (void)note;
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];

    [defaults registerDefaults:@{
        ac_list_mode_key : @YES,
        ac_sensitivity_key : @(AC_DEFAULT_SENSITIVITY),
        ac_confirm_width_key : @(AC_CONFIRM_WIDTH),
        ac_orphan_width_key : @(AC_ORPHAN_WIDTH),
        ac_leave_stub_key : @NO,
    }];
    _sensitivity = (int)[defaults integerForKey:ac_sensitivity_key];
    if (_sensitivity < SCAN_SENSITIVITY_STRICT || _sensitivity > SCAN_SENSITIVITY_DEEP) {
        _sensitivity = AC_DEFAULT_SENSITIVITY;
    }
    [self build_menu];
    [self build_window];
    if ([defaults boolForKey:ac_list_mode_key]) {
        [self apply_list_mode:YES];
    }
    [_window center];
    [_window makeKeyAndOrderFront:nil];
    [NSApp activate];
}

/*
 * applicationDidBecomeActive: — refresh the list, since apps may have been
 * installed or removed while another program was in front.
 *
 * Inputs:
 *   note — activation notification (unused)
 */
- (void)
applicationDidBecomeActive:(NSNotification *)note
{
    (void)note;
    if (_list_mode) {
        [self reload_apps];
    }
}

/*
 * applicationShouldTerminateAfterLastWindowClosed: — quit with the window.
 *
 * Inputs:
 *   app — the application (unused)
 * Output:
 *   YES.
 */
- (BOOL)
applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app
{
    (void)app;
    return YES;
}

/*
 * numberOfRowsInTableView: — one row per discovered app.
 *
 * Inputs:
 *   table — the app table (unused)
 * Output:
 *   number of apps.
 */
- (NSInteger)
numberOfRowsInTableView:(NSTableView *)table
{
    (void)table;
    return (NSInteger)_items.count;
}

/*
 * tableView:viewForTableColumn:row: — fill a (reused) row view for one app.
 *
 * Inputs:
 *   table  — the app table
 *   column — the single column (unused)
 *   row    — row index
 * Output:
 *   the configured row view.
 */
- (NSView *)
tableView:(NSTableView *)table
viewForTableColumn:(NSTableColumn *)column
              row:(NSInteger)row
{
    (void)column;
    AcAppCell *cell = [table makeViewWithIdentifier:@"app" owner:self];
    AcAppItem *item = _items[(NSUInteger)row];

    if (cell == nil) {
        cell = [AcAppCell new];
        cell.identifier = @"app";
        cell.trash_button.target = self;
        cell.trash_button.action = @selector(trash_clicked:);
    }
    cell.imageView.image = item.icon;
    cell.textField.stringValue = item.name;
    cell.path_field.stringValue = item.path.stringByAbbreviatingWithTildeInPath;
    return cell;
}

@end

static AcController *g_controller;

/*
 * main — start the application with AcController as its delegate.
 */
int
main(void)
{
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];

        g_controller = [AcController new];
        app.activationPolicy = NSApplicationActivationPolicyRegular;
        app.delegate = g_controller;
        [app run];
    }
    return 0;
}
