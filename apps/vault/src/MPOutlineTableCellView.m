//
//  MPOutlineTableCellView.m
//  MacPass
//
//  Created by Michael Starke on 26.09.18.
//  Copyright © 2018 HicknHack Software GmbH. All rights reserved.
//

#import "MPOutlineTableCellView.h"
#import "shared_ui.h"

@implementation MPOutlineTableCellView

@synthesize count = _count;

/*
 * initWithFrame: — a group's cell, as MacPass's OutlineView interface
 * file drew it: a 17 point icon 3 points in, the title 8 points to its
 * right, and the entry count as a small bold inline button 3 points from
 * the right edge (hidden for an empty group).
 *
 * Inputs:
 *   frameRect — the cell's frame
 *
 * Output: the cell, its imageView, textField and countButton set.
 */
- (instancetype)initWithFrame:(NSRect)frameRect {
  self = [super initWithFrame:frameRect];
  if(self) {
    NSImageView *imageView = shared_ui_image_view(nil, 17, 17);
    imageView.wantsLayer = YES;
    imageView.refusesFirstResponder = YES;

    NSTextField *textField = [NSTextField labelWithString:@""];
    textField.translatesAutoresizingMaskIntoConstraints = NO;
    textField.lineBreakMode = NSLineBreakByTruncatingTail;
    [textField setContentHuggingPriority:249 forOrientation:NSLayoutConstraintOrientationHorizontal];
    [textField setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
    [textField setContentCompressionResistancePriority:749 forOrientation:NSLayoutConstraintOrientationHorizontal];

    NSButton *countButton = [NSButton buttonWithTitle:@"0" target:nil action:NULL];
    countButton.translatesAutoresizingMaskIntoConstraints = NO;
    countButton.bezelStyle = NSBezelStyleInline;
    countButton.font = [NSFont boldSystemFontOfSize:NSFont.smallSystemFontSize];
    countButton.refusesFirstResponder = YES;
    [countButton setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

    [self addSubview:imageView];
    [self addSubview:textField];
    [self addSubview:countButton];
    [NSLayoutConstraint activateConstraints:@[
      [imageView.topAnchor constraintEqualToAnchor:textField.topAnchor],
      [imageView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:3],
      [textField.leadingAnchor constraintEqualToAnchor:imageView.trailingAnchor constant:8],
      [imageView.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
      [textField.bottomAnchor constraintEqualToAnchor:imageView.bottomAnchor],
      [self.trailingAnchor constraintEqualToAnchor:countButton.trailingAnchor constant:3],
      [countButton.leadingAnchor constraintEqualToAnchor:textField.trailingAnchor constant:8],
      [countButton.centerYAnchor constraintEqualToAnchor:textField.centerYAnchor],
    ]];
    self.imageView = imageView;
    self.textField = textField;
    _countButton = countButton;

    [self _setupDefaults];
    [self _updateCountDisplay];
  }
  return self;
}

- (void)setBackgroundStyle:(NSBackgroundStyle)backgroundStyle {
  super.backgroundStyle = backgroundStyle;
  self.countButton.cell.backgroundStyle = backgroundStyle;
}

- (void)_setupDefaults {
  _count = 0;
  _hideZeroCount = YES;
}

- (void)setCount:(NSInteger)count {
  if(_count != count) {
    _count = count;
    [self _updateCountDisplay];
  }
}

- (void)setHideZeroCount:(BOOL)hideZeroCount {
  if(_hideZeroCount != hideZeroCount) {
    _hideZeroCount = hideZeroCount;
    [self _updateCountDisplay];
  }
}

- (void)_updateCountDisplay {
  [((NSButtonCell *)self.countButton.cell) setHighlightsBy:0];
  self.countButton.title = [NSString stringWithFormat:@"%ld", _count];
  self.countButton.hidden = (self.hideZeroCount && self.count == 0);
}

@end
