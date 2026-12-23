/*
 * scan_progress.m — the tool panel of a long scan.
 */
#import "scan_progress.h"

#import "shared_tool_panel.h"
#import "shared_ui.h"

#include "look.h"

/* Seconds between redraws of the line: a dispatch to the main queue for each
 * of thousands of directory entries would swamp it and hold up the scan. */
static const CFTimeInterval redraw_interval = 0.1;

@interface scan_progress ()
@property (readwrite) BOOL cancelled;
@end

@implementation scan_progress {
    SharedToolPanel *_panel;
    NSTextField *_status;
    CFAbsoluteTime _shown;  /* when report: last redrew the line; the scan's thread only */
}

/*
 * init_with_headline:symbol: — see scan_progress.h.
 */
- (instancetype)
init_with_headline:(NSString *)headline symbol:(NSString *)symbol
{
    self = [super init];
    if (self == nil) {
        return nil;
    }
    NSProgressIndicator *bar = [[NSProgressIndicator alloc] init];

    bar.style = NSProgressIndicatorStyleBar;
    bar.indeterminate = YES;
    [bar startAnimation:nil];
    _status = [NSTextField labelWithString:@" "];
    _status.font = [NSFont systemFontOfSize:shared_look_ui_font];
    _status.textColor = NSColor.secondaryLabelColor;
    _status.alignment = NSTextAlignmentCenter;
    _status.lineBreakMode = NSLineBreakByTruncatingMiddle;

    NSStackView *content = [NSStackView stackViewWithViews:@[ bar, _status ]];

    content.orientation = NSUserInterfaceLayoutOrientationVertical;
    content.spacing = 8;
    /* A fixed width: the line changes several times a second. */
    for (NSView *view in @[ content, bar, _status ]) {
        [view.widthAnchor constraintEqualToConstant:look_progress_w].active = YES;
    }

    _panel = [SharedToolPanel panel_with_title:shared_ui_app_name() headline:headline subtitle:nil symbol:symbol
                                       content:content buttons:@[ @"Cancel" ] destructive:-1
                                       handler:^NSString *(NSInteger index) {
        return nil;
    }];
    return self;
}

/*
 * show_over: — see scan_progress.h. However the panel goes, but by close,
 * the user has had enough.
 */
- (void)
show_over:(NSWindow *)parent
{
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(panel_closed:)
                                               name:NSWindowWillCloseNotification object:_panel.window];
    [_panel show_over:parent];
}

/*
 * panel_closed: — Cancel, Escape or the close box.
 *
 * Inputs:
 *   note — the notification
 */
- (void)
panel_closed:(NSNotification *)note
{
    self.cancelled = YES;
}

/*
 * set_status: — see scan_progress.h.
 */
- (void)
set_status:(NSString *)status
{
    _status.stringValue = status;
}

/*
 * report: — see scan_progress.h.
 */
- (BOOL)
report:(const char *)where
{
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();

    if (now - _shown >= redraw_interval) {
        NSString *path = [NSFileManager.defaultManager stringWithFileSystemRepresentation:where
                                                                                  length:strlen(where)];

        _shown = now;
        path = path.stringByAbbreviatingWithTildeInPath ?: @"";
        dispatch_async(dispatch_get_main_queue(), ^{
            [self set_status:path];
        });
    }
    return !self.cancelled;
}

/*
 * close — see scan_progress.h.
 */
- (void)
close
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [_panel.window close];
}

@end
