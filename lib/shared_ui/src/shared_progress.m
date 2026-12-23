/*
 * shared_progress.m — the tool panel of long work.
 */
#import "shared_progress.h"

#import "shared_look.h"
#import "shared_tool_panel.h"
#import "shared_ui.h"

/* Seconds between redraws of the line: a dispatch to the main queue for each
 * of thousands of directory entries would swamp it and hold up the work. */
static const CFTimeInterval redraw_interval = 0.1;

/* Width of the bar and of the line under it. */
static const CGFloat progress_w = 460.0;

@interface shared_progress ()
@property (readwrite) BOOL cancelled;
@end

@implementation shared_progress {
    SharedToolPanel *_panel;
    NSProgressIndicator *_bar;
    NSTextField *_status;
    CFAbsoluteTime _shown;  /* when a report last redrew the panel; the work's thread only */
}

/*
 * init_with_headline:symbol: — see shared_progress.h.
 */
- (instancetype)
init_with_headline:(NSString *)headline symbol:(NSString *)symbol
{
    self = [super init];
    if (self == nil) {
        return nil;
    }
    _bar = [[NSProgressIndicator alloc] init];
    _bar.style = NSProgressIndicatorStyleBar;
    _bar.indeterminate = YES;
    _bar.maxValue = 1.0;
    [_bar startAnimation:nil];
    _status = [NSTextField labelWithString:@" "];
    _status.font = [NSFont systemFontOfSize:shared_look_ui_font];
    _status.textColor = NSColor.secondaryLabelColor;
    _status.alignment = NSTextAlignmentCenter;
    _status.lineBreakMode = NSLineBreakByTruncatingMiddle;

    NSStackView *content = [NSStackView stackViewWithViews:@[ _bar, _status ]];

    content.orientation = NSUserInterfaceLayoutOrientationVertical;
    content.spacing = 8;
    /* A fixed width: the line changes several times a second. */
    for (NSView *view in @[ content, _bar, _status ]) {
        [view.widthAnchor constraintEqualToConstant:progress_w].active = YES;
    }

    _panel = [SharedToolPanel panel_with_title:shared_ui_app_name() headline:headline subtitle:nil symbol:symbol
                                       content:content buttons:@[ @"Cancel" ] destructive:-1
                                       handler:^NSString *(NSInteger index) {
        return nil;
    }];
    return self;
}

/*
 * show_over: — see shared_progress.h. However the panel goes, but by close,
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
 * set_status: — see shared_progress.h.
 */
- (void)
set_status:(NSString *)status
{
    _status.stringValue = status;
}

/*
 * redraw_due — whether the panel was last redrawn long enough ago to do it
 * again; if so, that is now. The work's thread only.
 *
 * Output:
 *   YES to redraw.
 */
- (BOOL)
redraw_due
{
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();

    if (now - _shown < redraw_interval) {
        return NO;
    }
    _shown = now;
    return YES;
}

/*
 * report: — see shared_progress.h.
 */
- (BOOL)
report:(const char *)where
{
    if ([self redraw_due]) {
        NSString *path = [NSFileManager.defaultManager stringWithFileSystemRepresentation:where
                                                                                  length:strlen(where)];

        path = path.stringByAbbreviatingWithTildeInPath ?: @"";
        dispatch_async(dispatch_get_main_queue(), ^{
            [self set_status:path];
        });
    }
    return !self.cancelled;
}

/*
 * report:fraction: — see shared_progress.h.
 */
- (BOOL)
report:(NSString *)status fraction:(double)fraction
{
    if ([self redraw_due]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (status != nil) {
                [self set_status:status];
            }
            if (fraction >= 0) {
                self->_bar.indeterminate = NO;
                self->_bar.doubleValue = fraction;
            }
        });
    }
    return !self.cancelled;
}

/*
 * close — see shared_progress.h.
 */
- (void)
close
{
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [_panel.window close];
}

@end
