/*
 * drop_view.m — the dropzone.
 */
#import "drop_view.h"

#import "app_inventory.h"

/*
 * dropped_apps — the deletable .app paths on a drag pasteboard.
 *
 * Inputs:
 *   pb — drag pasteboard
 * Output:
 *   array of paths accepted by app_is_candidate(), possibly empty.
 */
static NSArray<NSString *> *
dropped_apps(NSPasteboard *pb)
{
    NSArray<NSURL *> *urls = [pb readObjectsForClasses:@[ NSURL.class ]
                                               options:@{ NSPasteboardURLReadingFileURLsOnlyKey : @YES }];
    NSMutableArray<NSString *> *paths = [NSMutableArray array];

    for (NSURL *url in urls) {
        if (app_is_candidate(url.path) && ![paths containsObject:url.path]) {
            [paths addObject:url.path];
        }
    }
    return paths;
}

@implementation drop_view {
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
    if (!self.enabled || dropped_apps(sender.draggingPasteboard).count == 0) {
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
    [self set_highlight:NO];
}

/*
 * performDragOperation: — hand the dropped apps to on_drop. The callback runs
 * on the next run-loop turn so what it opens does not hold up the drag session.
 *
 * Inputs:
 *   sender — the drag
 * Output:
 *   YES if any app was dropped.
 */
- (BOOL)
performDragOperation:(id<NSDraggingInfo>)sender
{
    NSArray<NSString *> *paths = dropped_apps(sender.draggingPasteboard);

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
