/*
 * setup_row.m — a step of the setup checklist.
 */
#import "setup_row.h"

#import "shared_settings.h"
#import "shared_ui.h"

#include "look.h"

@implementation setup_row {
    setup_step *_step;
    NSImageView *_mark;
    NSTextField *_title;
    NSTextField *_detail;
    NSButton *_button;
}

/*
 * init — see setup_row.h.  The button's column is kept free on every row, so
 * that the text wraps at the same place on all.
 */
- (instancetype)
init
{
    CGFloat text_x = look_setup_mark + look_setup_gap;
    CGFloat text_w = shared_settings_text_w() - text_x - look_setup_gap - look_setup_button_w;

    self = [super initWithFrame:NSZeroRect];
    if (self == nil) {
        return nil;
    }
    _mark = shared_ui_image_view(nil, look_setup_mark, look_setup_mark);
    _title = shared_ui_heading(@"");
    _detail = shared_ui_note(@"", text_w);
    _button = [NSButton buttonWithTitle:@"" target:self action:@selector(button_clicked:)];
    for (NSView *view in @[ _mark, _title, _detail, _button ]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:view];
    }
    [NSLayoutConstraint activateConstraints:@[
        [self.widthAnchor constraintEqualToConstant:shared_settings_text_w()],
        [_mark.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [_mark.centerYAnchor constraintEqualToAnchor:_title.centerYAnchor],
        [_title.topAnchor constraintEqualToAnchor:self.topAnchor],
        [_title.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:text_x],
        [_detail.topAnchor constraintEqualToAnchor:_title.bottomAnchor],
        [_detail.leadingAnchor constraintEqualToAnchor:_title.leadingAnchor],
        [_detail.widthAnchor constraintEqualToConstant:text_w],
        [_detail.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        [_button.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [_button.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
    ]];
    return self;
}

/*
 * show: — see setup_row.h.
 */
- (void)
show:(setup_step *)step
{
    static NSString *const symbols[] = {
        [setup_done] = @"checkmark.circle.fill",
        [setup_needed] = @"exclamationmark.triangle.fill",
        [setup_advised] = @"info.circle.fill",
        [setup_waiting] = @"circle.dotted",
    };
    static NSString *const words[] = {
        [setup_done] = @"Done",
        [setup_needed] = @"To do",
        [setup_advised] = @"Suggested",
        [setup_waiting] = @"Waiting",
    };
    static NSString *const buttons[] = {
        [setup_action_none] = @"",
        [setup_action_copy] = @"Copy Command",
        [setup_action_keychain] = @"Keychain Access",
        [setup_action_access] = @"Full Disk Access…",
        [setup_action_review] = @"Show the List",
        [setup_action_ask_notices] = @"Allow…",
        [setup_action_notices] = @"Notifications…",
        [setup_action_general] = @"General",
    };
    NSColor *colour = step.state == setup_done ? NSColor.systemGreenColor
                    : step.state == setup_needed ? NSColor.systemOrangeColor
                    : step.state == setup_advised ? NSColor.systemBlueColor : NSColor.tertiaryLabelColor;

    _step = step;
    _mark.image = shared_ui_symbol(symbols[step.state], look_setup_mark_pt);
    _mark.contentTintColor = colour;
    _mark.accessibilityLabel = words[step.state];
    _mark.toolTip = words[step.state];
    _title.stringValue = step.title;
    _detail.stringValue = step.detail;
    _button.title = buttons[step.action];
    _button.hidden = step.action == setup_action_none;
}

/*
 * button_clicked: — the button was clicked.
 *
 * Inputs:
 *   sender — the button
 */
- (void)
button_clicked:(id)sender
{
    self.clicked(_step);
}

@end
