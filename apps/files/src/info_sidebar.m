#import "info_sidebar.h"
#import "util.h"
#import "git_info.h"
#import <QuickLookThumbnailing/QuickLookThumbnailing.h>
#include <stdatomic.h>
#include <sys/stat.h>
#include <pwd.h>
#include <grp.h>

/* ── Layout constants (isFlipped = YES: y=0 at top, increases downward) ─── */
static const CGFloat pad          = 8.0;
static const CGFloat prev_h       = 150.0;   /* thumbnail area height */
static const CGFloat icon_edge    = 128.0;   /* an item's icon in that area */

/* How long a thumbnail may take before the item's icon stands in for it.
 * Quick Look usually answers well inside this, so moving through a folder
 * goes from thumbnail to thumbnail without the icon flashing in between. */
static const NSTimeInterval icon_grace = 0.15;

/* How long an item's facts may take before the rows are cleared: until then
 * they keep the last item's, so that moving through a folder does not
 * flicker; longer means a slow or dead volume. */
static const NSTimeInterval facts_grace = 0.2;
static const CGFloat row_h        = 18.0;    /* metadata row height */
static const CGFloat name_h       = 34.0;    /* name label (up to 2 lines) */
static const CGFloat key_w        = 70.0;    /* key column width */
static const CGFloat key_val_gap  = 4.0;     /* gap between key and value */

static const CGFloat sep1_y       = pad + prev_h + 6.0;           /* 164 */
static const CGFloat name_y       = sep1_y + 1.0 + 6.0;           /* 171 */
static const CGFloat sep2_y       = name_y + name_h + 4.0;        /* 209 */
static const CGFloat first_row_y  = sep2_y + 1.0 + 6.0;           /* 216 */

/* Metadata rows, in display order; indexes row_keys and _row_vals. The git
 * rows come last, so hiding them leaves the others where they are; they are
 * shown only for the top folder of a git working tree. */
enum { row_kind, row_opens_with, row_size, row_created, row_modified,
       row_owner, row_group, row_permissions,
       row_branch, row_pushed, row_remote, row_count };
static const NSUInteger row_first_git = row_branch;
static NSString * const row_keys[row_count] = {
    [row_kind]        = @"Kind",
    [row_opens_with]  = @"Opens with",
    [row_size]        = @"Size",
    [row_created]     = @"Created",
    [row_modified]    = @"Modified",
    [row_owner]       = @"Owner",
    [row_group]       = @"Group",
    [row_permissions] = @"Permissions",
    [row_branch]      = @"Branch",
    [row_pushed]      = @"Pushed",
    [row_remote]      = @"Remote",
};

/*
 * format_mode — POSIX permission bits as a 9-character rwxrwxrwx string.
 *
 * Inputs:
 *   mode — st_mode from stat(2)
 *
 * Output: NSString like "rwxr-xr-x"
 */
static NSString *
format_mode(mode_t mode)
{
    char buf[10];
    buf[0] = (mode & S_IRUSR) ? 'r' : '-';
    buf[1] = (mode & S_IWUSR) ? 'w' : '-';
    buf[2] = (mode & S_IXUSR) ? 'x' : '-';
    buf[3] = (mode & S_IRGRP) ? 'r' : '-';
    buf[4] = (mode & S_IWGRP) ? 'w' : '-';
    buf[5] = (mode & S_IXGRP) ? 'x' : '-';
    buf[6] = (mode & S_IROTH) ? 'r' : '-';
    buf[7] = (mode & S_IWOTH) ? 'w' : '-';
    buf[8] = (mode & S_IXOTH) ? 'x' : '-';
    buf[9] = '\0';
    return @(buf);
}

/*
 * account_name — a user's or group's name, or its number when it has none.
 *
 * Inputs:
 *   name — the name found, or NULL
 *   id   — the numeric id
 *
 * Output: the text.
 */
static NSString *
account_name(const char *name, unsigned id)
{
    return name != NULL ? @(name) : [NSString stringWithFormat:@"%u", id];
}

/* What the sidebar shows of one item, read off the main thread. */
@interface files_item_facts : NSObject
@property (nonatomic, copy)   NSString *name, *kind, *opens_with, *owner, *group, *permissions;
@property (nonatomic, strong) NSNumber *size;             /* nil for a folder         */
@property (nonatomic, strong) NSDate   *created, *modified;
@property (nonatomic, strong) NSImage  *icon;
@property (nonatomic, assign) BOOL      plain_folder;     /* a folder, not a package  */
@property (nonatomic, assign) BOOL      git;              /* a working tree's top     */
@end

@implementation files_item_facts
@end

/*
 * read_facts — read what the sidebar shows of an item. Blocks for as long
 * as its volume takes; call off the main thread.
 *
 * Inputs:
 *   url — the item
 *
 * Output: the facts; "—" and nil where something could not be read.
 */
static files_item_facts *
read_facts(NSURL *url)
{
    files_item_facts *facts = [[files_item_facts alloc] init];
    NSDictionary<NSURLResourceKey, id> *res =
        [url resourceValuesForKeys:@[
            NSURLNameKey, NSURLIsDirectoryKey,
            NSURLIsPackageKey, NSURLFileSizeKey, NSURLCreationDateKey,
            NSURLContentModificationDateKey,
        ] error:nil];
    BOOL is_dir = [res[NSURLIsDirectoryKey] boolValue];

    facts.name         = res[NSURLNameKey] ?: url.lastPathComponent ?: @"";
    facts.kind         = files_kind_text(url);
    facts.opens_with   = files_opens_with_text(url);
    facts.size         = is_dir ? nil : res[NSURLFileSizeKey];
    facts.created      = res[NSURLCreationDateKey];
    facts.modified     = res[NSURLContentModificationDateKey];
    facts.plain_folder = is_dir && ![res[NSURLIsPackageKey] boolValue];
    facts.git          = facts.plain_folder && files_is_git_repo(url);
    facts.icon         = files_icon_for_url(url, icon_edge, NO);

    struct stat st;
    if (lstat(url.fileSystemRepresentation, &st) == 0) {
        char          buf[256];
        struct passwd pw, *pw_res = NULL;
        struct group  gr, *gr_res = NULL;
        facts.permissions = format_mode(st.st_mode);
        getpwuid_r(st.st_uid, &pw, buf, sizeof(buf), &pw_res);
        facts.owner = account_name(pw_res ? pw.pw_name : NULL, st.st_uid);
        getgrgid_r(st.st_gid, &gr, buf, sizeof(buf), &gr_res);
        facts.group = account_name(gr_res ? gr.gr_name : NULL, st.st_gid);
    } else {
        facts.permissions = facts.owner = facts.group = @"—";
    }
    return facts;
}

/*
 * multi_selection_icon — the image shown for a multi-item selection:
 * documents.png from the app bundle (copied there by the Makefile), falling
 * back to the system "multiple documents" image. Loaded from disk once.
 *
 * Output: shared NSImage (never nil).
 */
static NSImage *
multi_selection_icon(void)
{
    static NSImage *icon;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *path = [NSBundle.mainBundle pathForResource:@"documents" ofType:@"png"];
        icon = path ? [[NSImage alloc] initWithContentsOfFile:path] : nil;
        if (!icon) icon = [NSImage imageNamed:NSImageNameMultipleDocuments];
    });
    return icon;
}

@implementation FilesInfoSidebar {
    NSImageView  *_preview_view;
    NSTextField  *_name_label;
    NSTextField  *_row_vals[row_count]; /* parallel to row_keys */
    NSTextField  *_row_key_labels[row_count];

    NSURL        *_facts_url;           /* the item the rows describe, or nil */
    NSUInteger    _git_generation;      /* stale guard for git reads */
    atomic_ulong  _shown;               /* counts what was asked for: a read for anything
                                         * but the latest is dropped (and stops early) */

    QLThumbnailGenerationRequest *_pending_request;
}

/*
 * isFlipped — makes the view's coordinate system top-down so the layout
 * constants read as distances from the top edge.
 *
 * Output: YES.
 */
- (BOOL)
isFlipped
{
    return YES;
}

/*
 * initWithFrame: — builds all subviews.
 *
 * Inputs:
 *   frame — initial frame (width should be 220)
 *
 * Output: self or nil.
 */
- (instancetype)
initWithFrame:(NSRect)frame
{
    self = [super initWithFrame:frame];
    if (!self) return nil;
    [self build_views];
    return self;
}

/* ── Drawing ─────────────────────────────────────────────────────────────── */

/*
 * drawRect: — fills the background. The split view's divider is the
 * separator at its left.
 *
 * Inputs:
 *   dirty — region to redraw
 */
- (void)
drawRect:(NSRect)dirty
{
    [NSColor.windowBackgroundColor setFill];
    NSRectFill(dirty);
}

/* ── Construction ────────────────────────────────────────────────────────── */

/*
 * build_views — creates and positions all static subviews.
 */
- (void)
build_views
{
    CGFloat w         = self.bounds.size.width;
    CGFloat content_w = w - 2.0 * pad;
    CGFloat val_x     = pad + key_w + key_val_gap;
    CGFloat val_w     = w - val_x - pad;

    /* ── Thumbnail ── */
    _preview_view = [[NSImageView alloc]
        initWithFrame:NSMakeRect(pad, pad, content_w, prev_h)];
    _preview_view.imageAlignment = NSImageAlignCenter;
    _preview_view.autoresizingMask = NSViewWidthSizable;
    [self addSubview:_preview_view];

    /* ── Separator 1 ── */
    NSBox *sep1      = [[NSBox alloc] initWithFrame:NSMakeRect(0, sep1_y, w, 1)];
    sep1.boxType     = NSBoxSeparator;
    sep1.autoresizingMask = NSViewWidthSizable;
    [self addSubview:sep1];

    /* ── Name label ── */
    _name_label = [NSTextField labelWithString:@""];
    _name_label.frame                = NSMakeRect(pad, name_y, content_w, name_h);
    _name_label.alignment            = NSTextAlignmentCenter;
    _name_label.font                 = [NSFont boldSystemFontOfSize:12.0];
    _name_label.lineBreakMode        = NSLineBreakByTruncatingMiddle;
    _name_label.maximumNumberOfLines = 2;
    _name_label.autoresizingMask     = NSViewWidthSizable;
    [self addSubview:_name_label];

    /* ── Separator 2 ── */
    NSBox *sep2      = [[NSBox alloc] initWithFrame:NSMakeRect(0, sep2_y, w, 1)];
    sep2.boxType     = NSBoxSeparator;
    sep2.autoresizingMask = NSViewWidthSizable;
    [self addSubview:sep2];

    /* ── Metadata rows ── */
    for (NSUInteger i = 0; i < row_count; i++) {
        CGFloat y = first_row_y + i * row_h;

        NSTextField *key_lbl = [NSTextField labelWithString:
            [row_keys[i] stringByAppendingString:@":"]];
        key_lbl.frame             = NSMakeRect(pad, y, key_w, row_h);
        key_lbl.alignment         = NSTextAlignmentRight;
        key_lbl.font              = [NSFont systemFontOfSize:10.0];
        key_lbl.textColor         = NSColor.secondaryLabelColor;
        key_lbl.autoresizingMask  = NSViewMaxXMargin;
        [self addSubview:key_lbl];
        _row_key_labels[i] = key_lbl;

        _row_vals[i] = [NSTextField labelWithString:@"—"];
        _row_vals[i].frame            = NSMakeRect(val_x, y, val_w, row_h);
        _row_vals[i].font             = [NSFont systemFontOfSize:11.0];
        _row_vals[i].lineBreakMode    = NSLineBreakByTruncatingTail;
        _row_vals[i].autoresizingMask = NSViewWidthSizable;
        [self addSubview:_row_vals[i]];
    }
    _row_vals[row_remote].selectable = YES;  /* so the URL can be copied */
    [self set_git_rows_visible:NO];
}

/* ── Helpers ─────────────────────────────────────────────────────────────── */

/*
 * show_preview:scale_up: — puts an image in the thumbnail area.
 *
 * Inputs:
 *   image    — image to show
 *   scale_up — YES to enlarge an image smaller than the area until it fits
 *              it, NO to show it no larger than its own size
 *
 * An item's icon is shown at icon_edge, not enlarged: enlarged, it is drawn
 * from the icon's 512 px representation, 1 MB plus a layer copy that stay
 * loaded for each file type ever selected, because the file list's icon
 * cache keeps the type's icon alive.
 */
- (void)
show_preview:(NSImage *)image scale_up:(BOOL)scale_up
{
    _preview_view.imageScaling = scale_up ? NSImageScaleProportionallyUpOrDown
                                          : NSImageScaleProportionallyDown;
    _preview_view.image = image;
}

/*
 * set_git_rows_visible: — shows or hides the Branch, Pushed and Remote
 * rows. Hiding also drops any git read still in flight (_git_generation).
 *
 * Inputs:
 *   visible — YES to show the git rows
 */
- (void)
set_git_rows_visible:(BOOL)visible
{
    _git_generation++;
    for (NSUInteger i = row_first_git; i < row_count; i++) {
        _row_key_labels[i].hidden = !visible;
        _row_vals[i].hidden       = !visible;
    }
}

/*
 * cancel_pending — cancels any in-flight QL thumbnail request. A completion
 * that still arrives afterwards fails the identity check in show_url:.
 */
- (void)
cancel_pending
{
    if (_pending_request) {
        [QLThumbnailGenerator.sharedGenerator cancelRequest:_pending_request];
        _pending_request = nil;
    }
}

/*
 * request_thumbnail: — asks Quick Look for a thumbnail of url sized to the
 * preview view (in points, at the window's backing scale) and shows it when
 * it arrives, unless a newer request or clear/cancel has superseded it.
 * Until then the area keeps what it showed; the icon replaces that if
 * Quick Look has no thumbnail, or has not answered within icon_grace.
 *
 * Inputs:
 *   url  — item to thumbnail
 *   icon — its icon
 */
- (void)
request_thumbnail:(NSURL *)url icon:(NSImage *)icon
{
    CGFloat scale = self.window.backingScaleFactor;
    if (scale <= 0) scale = 2.0;

    QLThumbnailGenerationRequest *req = [[QLThumbnailGenerationRequest alloc]
        initWithFileAtURL:url
                     size:_preview_view.bounds.size
                    scale:scale
      representationTypes:QLThumbnailGenerationRequestRepresentationTypeThumbnail];
    _pending_request = req;

    __weak FilesInfoSidebar *ws = self;
    [QLThumbnailGenerator.sharedGenerator
        generateBestRepresentationForRequest:req
        completionHandler:^(QLThumbnailRepresentation *rep, NSError *err) {
            dispatch_async(dispatch_get_main_queue(), ^{
                FilesInfoSidebar *s = ws;
                if (!s || s->_pending_request != req) return;
                s->_pending_request = nil;
                if (rep) {
                    [s show_preview:rep.NSImage scale_up:YES];
                } else {
                    [s show_preview:icon scale_up:NO];
                }
            });
        }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(icon_grace * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        FilesInfoSidebar *s = ws;
        if (s && s->_pending_request == req) [s show_preview:icon scale_up:NO];
    });
}

/* ── Public API ──────────────────────────────────────────────────────────── */

/*
 * show_url: — shows the QL thumbnail and metadata for a single item, once
 * they have been read in the background (read_facts).
 *
 * Inputs:
 *   url — file-system URL of the item to inspect
 */
- (void)
show_url:(NSURL *)url
{
    [self cancel_pending];
    unsigned long shown = atomic_fetch_add(&_shown, 1) + 1;
    _name_label.stringValue = url.lastPathComponent ?: @"";

    __weak FilesInfoSidebar *ws = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        files_item_facts *facts = read_facts(url);
        dispatch_async(dispatch_get_main_queue(), ^{
            FilesInfoSidebar *s = ws;
            if (s && atomic_load(&s->_shown) == shown) [s show_facts:facts of:url];
        });
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(facts_grace * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        FilesInfoSidebar *s = ws;
        if (s && atomic_load(&s->_shown) == shown && ![s->_facts_url isEqual:url]) [s clear_rows];
    });
}

/*
 * show_facts:of: — puts an item's facts in the rows.
 * Files and packages show their QL thumbnail, or their icon when there is
 * none (request_thumbnail:icon:). A plain folder shows its icon at once: its
 * thumbnail would be that icon anyway (minus the git badge of a working
 * tree). The top folder of a git working tree also shows its branch, push
 * state and remote, read by git in the background.
 *
 * Inputs:
 *   facts — what was read
 *   url   — the item
 */
- (void)
show_facts:(files_item_facts *)facts of:(NSURL *)url
{
    _facts_url = url;
    _name_label.stringValue                = facts.name;
    _row_vals[row_kind].stringValue        = facts.kind;
    _row_vals[row_opens_with].stringValue  = facts.opens_with;
    _row_vals[row_size].stringValue        =
        facts.size ? files_format_bytes(facts.size.longLongValue) : @"—";
    _row_vals[row_size].toolTip            = nil;
    _row_vals[row_created].stringValue     =
        files_format_date(facts.created, NSDateFormatterMediumStyle);
    _row_vals[row_modified].stringValue    =
        files_format_date(facts.modified, NSDateFormatterMediumStyle);
    _row_vals[row_permissions].stringValue = facts.permissions;
    _row_vals[row_owner].stringValue       = facts.owner;
    _row_vals[row_group].stringValue       = facts.group;

    if (facts.plain_folder) {
        [self show_preview:facts.icon scale_up:NO];
    } else {
        [self request_thumbnail:url icon:facts.icon];
    }

    [self set_git_rows_visible:facts.git];
    if (facts.git) {
        NSUInteger gen = _git_generation;
        __weak FilesInfoSidebar *ws = self;
        files_git_show(url, _row_vals[row_branch], _row_vals[row_pushed],
                       _row_vals[row_remote], ^BOOL {
            FilesInfoSidebar *s = ws;
            return s && s->_git_generation == gen;
        });
    }
}

/*
 * show_urls: — shows aggregate info for a multi-item selection: item count
 * and the combined size of the selected files. Folder contents are not
 * walked; when folders are selected the size is marked "excl. folders", and
 * is "—" if only folders are selected.
 *
 * Inputs:
 *   urls — selected URLs (count > 1)
 */
- (void)
show_urls:(NSArray<NSURL *> *)urls
{
    [self cancel_pending];
    unsigned long shown = atomic_fetch_add(&_shown, 1) + 1;
    [self clear_rows];

    [self show_preview:multi_selection_icon() scale_up:YES];
    _name_label.stringValue  = [NSString stringWithFormat:@"%lu items selected",
                                 (unsigned long)urls.count];

    __weak FilesInfoSidebar *ws = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray<NSURLResourceKey> *keys = @[NSURLIsDirectoryKey, NSURLFileSizeKey];
        int64_t    total    = 0;
        NSUInteger n_files  = 0;
        for (NSURL *u in urls) {
            FilesInfoSidebar *s = ws;
            if (!s || atomic_load(&s->_shown) != shown) return;
            NSDictionary<NSURLResourceKey, id> *res = [u resourceValuesForKeys:keys error:nil];
            if ([res[NSURLIsDirectoryKey] boolValue]) continue;
            total += [res[NSURLFileSizeKey] longLongValue];
            n_files++;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            FilesInfoSidebar *s = ws;
            if (!s || atomic_load(&s->_shown) != shown || n_files == 0) return;
            NSTextField *size = s->_row_vals[row_size];
            BOOL     has_dirs = n_files < urls.count;
            size.stringValue  = has_dirs
                ? [NSString stringWithFormat:@"%@ (excl. folders)", files_format_bytes(total)]
                : files_format_bytes(total);
            size.toolTip = has_dirs ? @"Folder contents are not counted in the total." : nil;
        });
    });
}

/*
 * clear_rows — every row back to "—", without the git ones.
 */
- (void)
clear_rows
{
    _facts_url = nil;
    for (NSUInteger i = 0; i < row_count; i++) {
        _row_vals[i].stringValue = @"—";
        _row_vals[i].toolTip     = nil;
    }
    [self set_git_rows_visible:NO];
}

/*
 * clear — resets to empty state when no item is selected (or the sidebar is
 * collapsed): cancels any in-flight Quick Look request and drops the
 * thumbnail image so it is not kept in memory.
 */
- (void)
clear
{
    [self cancel_pending];
    atomic_fetch_add(&_shown, 1);
    _preview_view.image = nil;
    _name_label.stringValue = @"";
    [self clear_rows];
}

@end
