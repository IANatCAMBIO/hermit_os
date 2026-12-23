/*
 * app_cell.m — a row of the app list.
 */
#import "app_cell.h"

#include "look.h"

@implementation app_cell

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

    NSImageView *icon = [[NSImageView alloc] init];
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
    /* As a toolbar's: only the glyph, on a rounded square under the mouse. */
    _trash_button = [NSButton buttonWithImage:glyph target:nil action:nil];
    _trash_button.bezelStyle = NSBezelStyleAccessoryBarAction;
    _trash_button.showsBorderOnlyWhileMouseInside = YES;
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
        [icon.widthAnchor constraintEqualToConstant:look_icon_side],
        [icon.heightAnchor constraintEqualToConstant:look_icon_side],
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

@end
