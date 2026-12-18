//
//  MPOverlayWindowController.m
//  MacPass
//
//  Created by Michael Starke on 03.03.13.
//  Copyright (c) 2013 HicknHack Software GmbH. All rights reserved.
//
//  This program is free software: you can redistribute it and/or modify
//  it under the terms of the GNU General Public License as published by
//  the Free Software Foundation, either version 3 of the License, or
//  (at your option) any later version.
//
//  This program is distributed in the hope that it will be useful,
//  but WITHOUT ANY WARRANTY; without even the implied warranty of
//
//  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
//  GNU General Public License for more details.
//
//  You should have received a copy of the GNU General Public License
//  along with this program.  If not, see <http://www.gnu.org/licenses/>.
//

#import "MPOverlayWindowController.h"
#import "MPOverlayView.h"
#import "vault_ui.h"
#import "shared_ui.h"

@interface MPOverlayWindowController () {
  BOOL _window_loaded;
}

@property (assign) BOOL isAnimating;
@property (weak) NSImageView *imageView;
@property (weak) NSTextField *textField;

@end

@implementation MPOverlayWindowController

+ (MPOverlayWindowController *)sharedController {
  static MPOverlayWindowController *sharedInstance;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    sharedInstance = [[MPOverlayWindowController alloc] initWithWindow:nil];
  });
  return sharedInstance;
}

/*
 * window — the overlay, built the first time it is asked for.
 * NSWindowController loads a window lazily only from an interface file, so
 * without one this does what it did: -loadWindow, then -windowDidLoad.
 *
 * Inputs: none
 * Output: the window.
 */
- (NSWindow *)window {
  if(!_window_loaded) {
    _window_loaded = YES;
    [self loadWindow];
    [self windowDidLoad];
  }
  return super.window;
}

/*
 * loadWindow — builds the overlay MacPass's OverlayWindow interface file
 * held: a borderless, see-through window whose content is an
 * MPOverlayView (a dark rounded rectangle) with a 64 point image at the
 * top, 20 points in, and a white label centred 8 points below it, 20
 * points above the bottom.
 *
 * Inputs: none
 * Output: none; sets self.window, self.imageView and self.textField.
 */
- (void)loadWindow {
  NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(196, 207, 151, 131)
                                                 styleMask:NSWindowStyleMaskBorderless
                                                   backing:NSBackingStoreBuffered
                                                     defer:YES];
  window.releasedWhenClosed = NO;
  window.allowsToolTipsWhenApplicationIsInactive = NO;
  window.autorecalculatesKeyViewLoop = NO;
  window.animationBehavior = NSWindowAnimationBehaviorDefault;

  MPOverlayView *content = [[MPOverlayView alloc] initWithFrame:NSMakeRect(0, 0, 151, 131)];
  window.contentView = content;

  NSImageView *imageView = shared_ui_image_view([NSImage imageNamed:NSImageNameActionTemplate], 64, 64);
  imageView.imageScaling = NSImageScaleProportionallyUpOrDown;
  imageView.refusesFirstResponder = YES;
  [content addSubview:imageView];

  NSTextField *textField = [NSTextField labelWithString:VAULT_UI_STRING(@"OverlayWindow", @"36.title", @"Label")];
  textField.translatesAutoresizingMaskIntoConstraints = NO;
  textField.font = [NSFont systemFontOfSize:14];
  textField.textColor = NSColor.whiteColor;
  textField.lineBreakMode = NSLineBreakByClipping;
  textField.refusesFirstResponder = YES;
  [textField setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  [content addSubview:textField];

  [NSLayoutConstraint activateConstraints:@[
    [textField.widthAnchor constraintGreaterThanOrEqualToConstant:39],
    [content.bottomAnchor constraintGreaterThanOrEqualToAnchor:textField.bottomAnchor constant:20],
    [textField.leadingAnchor constraintGreaterThanOrEqualToAnchor:content.leadingAnchor constant:20],
    [content.trailingAnchor constraintGreaterThanOrEqualToAnchor:textField.trailingAnchor constant:20],
    [imageView.centerXAnchor constraintEqualToAnchor:content.centerXAnchor],
    [imageView.topAnchor constraintEqualToAnchor:content.topAnchor constant:20],
    [imageView.centerXAnchor constraintEqualToAnchor:textField.centerXAnchor],
    [textField.topAnchor constraintEqualToAnchor:imageView.bottomAnchor constant:8],
    [content.bottomAnchor constraintEqualToAnchor:textField.bottomAnchor constant:20],
  ]];

  self.imageView = imageView;
  self.textField = textField;
  self.window = window;
}

- (void)windowDidLoad {
  [super windowDidLoad];
  self.window.alphaValue = 0;
  self.window.opaque = NO;
  self.window.hasShadow = YES;
  self.window.backgroundColor = NSColor.clearColor;
  
  self.textField.cell.backgroundStyle = NSBackgroundStyleLowered;
  self.imageView.cell.backgroundStyle = NSBackgroundStyleEmphasized;
  ((NSImageCell *)self.imageView.cell).imageAlignment = NSImageAlignCenter;
  self.imageView.contentTintColor = NSColor.textColor;
}

- (void)displayOverlayImage:(NSImage *)imageOrNil label:(NSString *)labelOrNil atView:(NSView *)view {
  if(!NSThread.currentThread.isMainThread) {
    NSAssert(NO, @"Must be called on main thread");
    return;
  }
  
  if(self.isAnimating) {
    return;
  }
  self.isAnimating = YES;
  /* make window transparent */
  
  self.window.alphaValue = 0;
  self.window.isVisible = YES;
  
  /* setup any provided images and labels*/
  self.imageView.image = imageOrNil;
  if(labelOrNil) {
    self.textField.stringValue = labelOrNil;
  }
  else {
    self.textField.stringValue = @"";
  }
  [self.textField sizeToFit];
  /*
   Center in view
   */
  if(view) {
    self.window.level = NSNormalWindowLevel;
    NSWindow *parentWindow = view.window;
    NSRect parentFrame = parentWindow.frame;
    NSRect myFrame = self.window.frame;
    NSPoint newOrigin = parentFrame.origin;
    newOrigin.x += 0.5 * (parentFrame.size.width - myFrame.size.width);
    newOrigin.y += 0.5 * (parentFrame.size.height - myFrame.size.height);
    [self.window setFrameOrigin:newOrigin];
    [parentWindow addChildWindow:self.window ordered:NSWindowAbove];
  }
  else {
    self.window.level = NSStatusWindowLevel;
    NSRect parentFrame = [NSScreen mainScreen].frame;
    NSRect myFrame = self.window.frame;
    NSPoint newOrigin = parentFrame.origin;
    newOrigin.x += 0.5 * (parentFrame.size.width - myFrame.size.width);
    newOrigin.y += 0.5 * (parentFrame.size.height - myFrame.size.height);
    [self.window setFrameOrigin:newOrigin];
  }
  [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
    context.duration = 0.2;
    [self.window animator].alphaValue = 1;
  } completionHandler:^{
    [self performSelector:@selector(_didEndAnimation) withObject:nil afterDelay:0.5];
  }];
}

- (void)_didEndAnimation {
  self.isAnimating = NO;
  [self.window close];
}

@end
