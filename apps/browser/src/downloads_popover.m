/*
 * downloads_popover — the Downloads popover (downloads_popover.h).
 */

#import "downloads_popover.h"

#import "look.h"
#import "shared_ui.h"
#import "ui_util.h"

#include "downloads.h"

static NSString *const files_bundle_id = @"io.camb.hermit.files";

/*
 * browser_downloads_folder — see downloads_popover.h.
 */
NSURL *
browser_downloads_folder(void)
{
    return [NSFileManager.defaultManager URLsForDirectory:NSDownloadsDirectory inDomains:NSUserDomainMask].firstObject;
}

/*
 * open_in_files — show a path in the Files app (io.camb.hermit.files): a file
 * is selected in its folder, a folder is opened.  When Files is not
 * installed the Finder does the same.
 *
 * Inputs:
 *   url — a file URL
 */
static void
open_in_files(NSURL *url)
{
    NSURL *files = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:files_bundle_id];
    if (files != nil) {
        /* Files reveals files and opens folders itself (its application:openURLs:). */
        [NSWorkspace.sharedWorkspace openURLs:@[url] withApplicationAtURL:files
                                configuration:[NSWorkspaceOpenConfiguration configuration] completionHandler:nil];
        return;
    }
    NSNumber *is_dir = nil, *is_pkg = nil;
    [url getResourceValue:&is_dir forKey:NSURLIsDirectoryKey error:NULL];
    [url getResourceValue:&is_pkg forKey:NSURLIsPackageKey error:NULL];
    if (is_dir.boolValue && !is_pkg.boolValue) {
        [NSWorkspace.sharedWorkspace openURL:url];
    } else {
        [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[url]];
    }
}

/*
 * detail_label — a row's text, giving way before the link beside it: the
 * name a little over the apps' text size, the rest in it.
 *
 * Inputs:
 *   text      — the words
 *   secondary — the date and size: the secondary colour, the apps' text
 *               size; NO for the name
 *
 * Output:
 *   the label.
 */
static NSTextField *
detail_label(NSString *text, BOOL secondary)
{
    NSTextField *label = [NSTextField labelWithString:text];
    label.font          = [NSFont systemFontOfSize:secondary ? shared_look_ui_font
                                                         : shared_look_ui_font + browser_look_downloads_name_grow];
    label.lineBreakMode = NSLineBreakByTruncatingMiddle;
    label.textColor     = secondary ? NSColor.secondaryLabelColor : NSColor.labelColor;
    [label setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                    forOrientation:NSLayoutConstraintOrientationHorizontal];
    return label;
}

/*
 * glyph_link — a row's link drawn as a symbol in the link colour, its
 * words the tooltip and what VoiceOver reads.
 *
 * Inputs:
 *   symbol — SF Symbol name
 *   words  — what it does
 *   target — receives the action
 *   action — sent on a click
 *   tag    — the file's index in the popover's list
 *
 * Output:
 *   the button.
 */
static NSButton *
glyph_link(NSString *symbol, NSString *words, id target, SEL action, NSInteger tag)
{
    NSButton *link = shared_ui_link(@"", target, action);
    link.image              = shared_ui_symbol(symbol, shared_look_ui_font);
    link.imagePosition      = NSImageOnly;
    link.contentTintColor   = shared_ui_color(shared_look_link);
    link.toolTip            = words;
    link.accessibilityLabel = words;
    link.tag                = tag;
    [link setContentCompressionResistancePriority:NSLayoutPriorityDefaultHigh
                                   forOrientation:NSLayoutConstraintOrientationHorizontal];
    return link;
}

/*
 * download_row — one download: its name over when it landed and its size,
 * then, a dot before each, Show in Files (a magnifying glass) and Open (a
 * play button).
 *
 * Inputs:
 *   url    — the file
 *   time   — when it landed, UNIX seconds
 *   tag    — the links' tag: the file's index in the popover's list
 *   target — the popover, which receives show_file: and open_file:
 *
 * Output:
 *   the row, browser_look_downloads_w wide.
 */
static NSView *
download_row(NSURL *url, int64_t time, NSInteger tag, id target)
{
    NSNumber *bytes = nil;
    [url getResourceValue:&bytes forKey:NSURLFileSizeKey error:NULL];
    NSString *when   = shared_ui_format_date(time, shared_ui_date_list);
    /* The dot before the first link ends the text, so it reads as the one
     * between the date and the size; the next is a label of its own. */
    NSString *detail = bytes == nil ? [when stringByAppendingString:@" · "]
        : [NSString stringWithFormat:@"%@ · %@ · ", when,
           [NSByteCountFormatter stringFromByteCount:bytes.longLongValue countStyle:NSByteCountFormatterCountStyleFile]];
    NSTextField *dot = detail_label(@" · ", YES);
    [dot setContentCompressionResistancePriority:NSLayoutPriorityDefaultHigh
                                  forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSStackView *second = [NSStackView stackViewWithViews:@[
        detail_label(detail, YES),
        glyph_link(@"magnifyingglass", @"Show in Files", target, @selector(show_file:), tag),
        dot,
        glyph_link(@"play.circle", @"Open", target, @selector(open_file:), tag),
    ]];
    second.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    second.alignment   = NSLayoutAttributeCenterY;
    second.spacing     = 0;

    NSStackView *row = shared_ui_vstack(@[detail_label(url.lastPathComponent, NO), second],
                                        browser_look_downloads_line_gap);
    [row.widthAnchor constraintEqualToConstant:browser_look_downloads_w].active = YES;
    return row;
}

@interface browser_downloads_popover () <NSPopoverDelegate>
@property (nonatomic, strong) NSArray<NSURL *> *files;   /* the rows' files; a link's tag indexes it */
@end

@implementation browser_downloads_popover

/*
 * init — build the popover from the record.
 *
 * Output:
 *   the popover.
 */
- (instancetype)
init
{
    if ((self = [super init]) == nil) {
        return nil;
    }
    self.behavior = NSPopoverBehaviorTransient;
    self.delegate = self;
    [self fill];
    return self;
}

/*
 * popoverDidShow: — nothing focused on opening: the window would put the
 * first link in focus, ringed as though tabbed to.  Tab still reaches the
 * links.
 *
 * Inputs:
 *   note — NSPopoverDidShowNotification (unused)
 */
- (void)
popoverDidShow:(NSNotification *)note
{
    [self.contentViewController.view.window makeFirstResponder:nil];
}

/*
 * fill — (re)build the content from the record as it stands: a row per
 * download, or a note that there are none, then the footer, the Open
 * Downloads Folder link with Clear at the trailing edge while there is
 * anything to clear.  A shown popover takes the new size.
 */
- (void)
fill
{
    size_t count = 0;
    browser_download_record *records = browser_downloads_recent(&count);
    NSMutableArray<NSURL *> *files = [NSMutableArray array];
    NSStackView *rows = shared_ui_vstack(@[], browser_look_downloads_row_gap);
    for (size_t i = 0; i < count; i++) {
        NSURL *url = [NSURL fileURLWithPath:browser_string(records[i].path)];
        [files addObject:url];
        [rows addArrangedSubview:download_row(url, records[i].time, (NSInteger)i, self)];
    }
    browser_downloads_free(records, count);
    if (count == 0) {
        [rows addArrangedSubview:shared_ui_note(@"Nothing downloaded yet.", browser_look_downloads_w)];
    }
    NSView *last = rows.arrangedSubviews.lastObject;
    NSStackView *footer = [NSStackView stackViewWithViews:@[shared_ui_link(@"Open Downloads Folder", self, @selector(open_folder:)),
                                                            shared_ui_spacer()]];
    if (count > 0) {
        [footer addArrangedSubview:shared_ui_link(@"Clear", self, @selector(clear:))];
    }
    footer.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    footer.translatesAutoresizingMaskIntoConstraints = NO;
    [footer.widthAnchor constraintEqualToConstant:browser_look_downloads_w].active = YES;
    [rows addArrangedSubview:footer];
    [rows setCustomSpacing:browser_look_downloads_footer_gap afterView:last];
    self.files = files;

    NSView *content = [[NSView alloc] initWithFrame:NSZeroRect];
    [content addSubview:rows];
    [NSLayoutConstraint activateConstraints:@[
        [rows.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:shared_look_tool_pad],
        [rows.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-shared_look_tool_pad],
        [rows.topAnchor constraintEqualToAnchor:content.topAnchor constant:shared_look_tool_pad],
        [rows.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-shared_look_tool_pad],
    ]];
    NSViewController *controller = [[NSViewController alloc] init];
    controller.view = content;
    [content layoutSubtreeIfNeeded];
    controller.preferredContentSize = content.fittingSize;
    self.contentViewController = controller;
}

/*
 * clear: — the footer's Clear: forget every download (the files stay in
 * the folder) and show the emptied list, the popover left open.
 *
 * Inputs:
 *   sender — the link (unused)
 */
- (void)
clear:(id)sender
{
    char *err = NULL;
    if (browser_downloads_clear(&err) != 0) {
        NSLog(@"[downloads] %s", err);
        free(err);
    }
    [self fill];
}

/*
 * show_file: — a row's magnifying glass: select its file in Files, and
 * close.
 *
 * Inputs:
 *   sender — the link, its tag the file's index
 */
- (void)
show_file:(NSButton *)sender
{
    if (sender.tag >= 0 && (NSUInteger)sender.tag < self.files.count) {
        open_in_files(self.files[(NSUInteger)sender.tag]);
    }
    [self close];
}

/*
 * open_file: — a row's Open link: open its file in the app the system
 * gives it, and close.
 *
 * Inputs:
 *   sender — the link, its tag the file's index
 */
- (void)
open_file:(NSButton *)sender
{
    if (sender.tag >= 0 && (NSUInteger)sender.tag < self.files.count) {
        [NSWorkspace.sharedWorkspace openURL:self.files[(NSUInteger)sender.tag]];
    }
    [self close];
}

/*
 * open_folder: — the last link: the Downloads folder in Files, and close.
 *
 * Inputs:
 *   sender — the link (unused)
 */
- (void)
open_folder:(id)sender
{
    NSURL *folder = browser_downloads_folder();
    if (folder != nil) {
        open_in_files(folder);
    }
    [self close];
}

@end
