//
//  MPPluginStatusTableCellView.m
//  MacPass
//
//  Created by Michael Starke on 30.12.18.
//  Copyright © 2018 HicknHack Software GmbH. All rights reserved.
//

#import "MPPluginStatusTableCellView.h"
#import "vault_ui.h"

@implementation MPPluginStatusTableCellView

/*
 * initWithFrame: — a plugin's status cell for the plugin browser (the cell
 * MacPass's PluginRepositoryBrowserView interface file held as the Status
 * column's prototype): the status text on the left and a small action
 * button on the right. Whoever shows the cell sets the button's target,
 * action and title.
 *
 * Inputs:
 *   frameRect — the cell's frame
 *
 * Output: the cell view.
 */
- (instancetype)initWithFrame:(NSRect)frameRect {
  self = [super initWithFrame:frameRect];
  if(self) {
    NSTextField *status_field = [NSTextField labelWithString:@""];
    status_field.translatesAutoresizingMaskIntoConstraints = NO;
    status_field.lineBreakMode = NSLineBreakByTruncatingTail;
    [status_field setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
    [status_field setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];

    NSButton *action_button = [NSButton buttonWithTitle:VAULT_UI_STRING(@"PluginRepositoryBrowserView", @"6jQ-Uk-uqD.title", @"Action")
                                                 target:nil
                                                 action:NULL];
    action_button.translatesAutoresizingMaskIntoConstraints = NO;
    action_button.bezelStyle = NSBezelStyleToolbar;
    action_button.controlSize = NSControlSizeSmall;
    action_button.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
    [action_button setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

    [self addSubview:status_field];
    [self addSubview:action_button];
    self.textField = status_field;
    self.actionButton = action_button;
    [NSLayoutConstraint activateConstraints:@[
      [status_field.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:2],
      [status_field.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
      [action_button.leadingAnchor constraintGreaterThanOrEqualToAnchor:status_field.trailingAnchor constant:8],
      [self.trailingAnchor constraintEqualToAnchor:action_button.trailingAnchor constant:20],
      [action_button.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
    ]];
  }
  return self;
}

@end
