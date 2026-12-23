//
//  MPAutotypeCandidateSelectionViewController.m
//  MacPass
//
//  Created by Michael Starke on 26.10.17.
//  Copyright © 2017 HicknHack Software GmbH. All rights reserved.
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
#import "MPAutotypeCandidateSelectionViewController.h"
#import "MPAutotypeContext.h"
#import "MPAutotypeDaemon.h"
#import "MPAutotypeEnvironment.h"
#import "MPExtendedTableCellView.h"
#import "vault_ui.h"

#import "KPKNode+IconImage.h"
#import "shared_ui.h"

#import <KeePassKit/KeePassKit.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>

#define CANDIDATE_STRING(key, english) VAULT_UI_STRING(@"AutotypeCandidateSelectionView", key, english)

static NSUserInterfaceItemIdentifier const candidate_cell_identifier = @"CandidateCell";

@interface MPAutotypeCandidateSelectionViewController () <NSTableViewDataSource, NSTableViewDelegate>
@property (strong) NSButton *selectAutotypeContextButton;
@property (strong) NSTableView *contextTableView;
@property (strong) NSTextField *messageTextField;
@property (strong) NSImageView *targetApplicationImageView;
@end

@implementation MPAutotypeCandidateSelectionViewController

/*
 * loadView — builds what MacPass's AutotypeCandidateSelectionView interface
 * file held: the target application's picture above the message, the table
 * of candidate entries below them, and Cancel and Perform Autotype at the
 * bottom right.
 *
 * Inputs: none
 * Output: none; sets self.view and the outlets.
 */
- (void)loadView {
  NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 480, 201)];
  view.translatesAutoresizingMaskIntoConstraints = NO;

  NSImageView *image_view = [[NSImageView alloc] initWithFrame:NSMakeRect(0, 0, 32, 32)];
  image_view.image = [NSImage imageNamed:NSImageNameApplicationIcon];
  image_view.imageScaling = NSImageScaleProportionallyUpOrDown;
  image_view.refusesFirstResponder = YES;
  image_view.translatesAutoresizingMaskIntoConstraints = NO;
  [image_view setContentHuggingPriority:251 forOrientation:NSLayoutConstraintOrientationHorizontal];
  [image_view setContentHuggingPriority:251 forOrientation:NSLayoutConstraintOrientationVertical];

  NSTextField *message = [NSTextField wrappingLabelWithString:CANDIDATE_STRING(@"gcf-gb-ZsF.title", @"There are multiple matches for the current window. Please select which match should be used.")];
  message.selectable = NO;
  message.translatesAutoresizingMaskIntoConstraints = NO;
  [message setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  [message setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];

  NSStackView *stack = [NSStackView stackViewWithViews:@[ image_view, message ]];
  stack.orientation = NSUserInterfaceLayoutOrientationVertical;
  stack.alignment = NSLayoutAttributeCenterX;
  stack.distribution = NSStackViewDistributionFill;
  stack.detachesHiddenViews = YES;
  [stack setHuggingPriority:249.99998 forOrientation:NSLayoutConstraintOrientationHorizontal];
  [stack setHuggingPriority:249.99998 forOrientation:NSLayoutConstraintOrientationVertical];
  stack.translatesAutoresizingMaskIntoConstraints = NO;

  NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:candidate_cell_identifier];
  column.width = 435;
  column.minWidth = 40;
  column.maxWidth = 1000;
  column.resizingMask = NSTableColumnAutoresizingMask;

  NSTableView *table = [[SharedTable alloc] initWithFrame:NSMakeRect(0, 0, 438, 38)];
  [table addTableColumn:column];
  table.headerView = nil;
  table.style = NSTableViewStyleFullWidth;
  table.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
  table.usesAlternatingRowBackgroundColors = YES;
  table.allowsColumnReordering = NO;
  table.allowsMultipleSelection = NO;
  table.allowsEmptySelection = NO;
  table.allowsTypeSelect = NO;
  table.allowsExpansionToolTips = YES;
  table.rowHeight = 36;
  table.intercellSpacing = NSMakeSize(3, 2);
  table.dataSource = self;
  table.delegate = self;
  table.target = self;
  table.doubleAction = @selector(selectAutotypeContext:);

  NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(20, 61, 440, 40)];
  scroll.documentView = table;
  scroll.borderType = NSBezelBorder;
  scroll.hasVerticalScroller = YES;
  scroll.autohidesScrollers = YES;
  scroll.usesPredominantAxisScrolling = NO;
  scroll.translatesAutoresizingMaskIntoConstraints = NO;
  [scroll setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationVertical];

  NSButton *cancel = [NSButton buttonWithTitle:CANDIDATE_STRING(@"60p-7v-Nje.title", @"Cancel") target:nil action:@selector(cancelSelection:)];
  cancel.keyEquivalent = @"\e";
  cancel.translatesAutoresizingMaskIntoConstraints = NO;
  [cancel setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  NSButton *perform = [NSButton buttonWithTitle:CANDIDATE_STRING(@"w7H-hx-CUF.title", @"Perform Autotype") target:self action:@selector(selectAutotypeContext:)];
  perform.keyEquivalent = @"\r";
  perform.translatesAutoresizingMaskIntoConstraints = NO;
  [perform setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];

  for(NSView *subview in @[ cancel, perform, stack, scroll ]) {
    [view addSubview:subview];
  }
  [NSLayoutConstraint activateConstraints:@[
    [image_view.widthAnchor constraintLessThanOrEqualToConstant:128],
    [image_view.heightAnchor constraintLessThanOrEqualToConstant:128],
    [stack.topAnchor constraintEqualToAnchor:view.topAnchor constant:20],
    [stack.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
    [view.trailingAnchor constraintEqualToAnchor:stack.trailingAnchor constant:20],
    [scroll.topAnchor constraintEqualToAnchor:stack.bottomAnchor constant:8],
    [scroll.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:20],
    [view.trailingAnchor constraintEqualToAnchor:scroll.trailingAnchor constant:20],
    [cancel.topAnchor constraintEqualToAnchor:scroll.bottomAnchor constant:20],
    [cancel.leadingAnchor constraintGreaterThanOrEqualToAnchor:view.leadingAnchor constant:20],
    [perform.leadingAnchor constraintEqualToAnchor:cancel.trailingAnchor constant:12],
    [perform.firstBaselineAnchor constraintEqualToAnchor:cancel.firstBaselineAnchor],
    [view.trailingAnchor constraintEqualToAnchor:perform.trailingAnchor constant:20],
    [view.bottomAnchor constraintEqualToAnchor:perform.bottomAnchor constant:20],
  ]];

  self.targetApplicationImageView = image_view;
  self.messageTextField = message;
  self.contextTableView = table;
  self.selectAutotypeContextButton = perform;
  self.view = view;
}

- (void)viewDidLoad {
  [super viewDidLoad];

  self.selectAutotypeContextButton.enabled = NO;

  NSRunningApplication *targetApplication = [NSRunningApplication runningApplicationWithProcessIdentifier:self.environment.pid];
  if(nil != targetApplication) {
    self.targetApplicationImageView.image = [self compose_info_image:nil];
    [self capture_target_window];
  }
  
  NSString *template = @"";
  if(self.candidates.count > 1) {
    template = NSLocalizedString(@"AUTOTYPE_CANDIDATE_SELECTION_WINDOW_MESSAGE_%@_%@", "Message text in the autotype selection window. Placeholder is %1 - applicationName, %2 windowTitle");
    self.messageTextField.stringValue = [NSString stringWithFormat:template, targetApplication.localizedName, self.environment.windowTitle];
    NSInteger rows = MIN(self.candidates.count, 5);
    [self.contextTableView.enclosingScrollView.heightAnchor constraintGreaterThanOrEqualToConstant:39 * rows].active = YES;
  }
  else {
    template = NSLocalizedString(@"AUTOTYPE_CANDIDATE_CONFIRMATION_WINDOW_MESSAGE_%@_%@", "Message text in the autotype confirmation window. Placeholder is %1 - applicationName, %2 windowTitle");
    self.messageTextField.stringValue = [NSString stringWithFormat:template, targetApplication.localizedName, self.environment.windowTitle];
    [self.contextTableView.enclosingScrollView.heightAnchor constraintEqualToConstant:39].active = YES;
  }

  NSNotification *notification = [NSNotification notificationWithName:NSTableViewSelectionDidChangeNotification object:self.contextTableView];
  [self tableViewSelectionDidChange:notification];
}

#pragma mark NSTableViewDataSource

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
  return self.candidates.count;
}

#pragma mark NSTableViewDelegate

/*
 * make_candidate_cell — a candidate row's cell view, as the interface
 * file's prototype was: the entry's icon at the top left, its title beside
 * it and the masked Autotype sequence below the title.
 *
 * Inputs: none
 * Output: the cell view, identified for reuse.
 */
- (MPExtendedTableCellView *)make_candidate_cell {
  MPExtendedTableCellView *cell = [[MPExtendedTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 435, 36)];
  cell.identifier = candidate_cell_identifier;

  NSImageView *icon = [[NSImageView alloc] initWithFrame:NSMakeRect(2, 20, 14, 14)];
  icon.image = [NSImage imageNamed:NSImageNameActionTemplate];
  icon.imageScaling = NSImageScaleProportionallyDown;
  icon.refusesFirstResponder = YES;
  icon.translatesAutoresizingMaskIntoConstraints = NO;
  [icon setContentHuggingPriority:251 forOrientation:NSLayoutConstraintOrientationHorizontal];
  [icon setContentHuggingPriority:251 forOrientation:NSLayoutConstraintOrientationVertical];

  NSTextField *title = [NSTextField labelWithString:CANDIDATE_STRING(@"TN3-3a-LaA.title", @"Title")];
  NSTextField *sequence = [NSTextField labelWithString:CANDIDATE_STRING(@"bvJ-2i-eMc.title", @"Sequence")];
  for(NSTextField *field in @[ title, sequence ]) {
    field.lineBreakMode = NSLineBreakByTruncatingTail;
    field.allowsExpansionToolTips = YES;
    field.cell.allowsUndo = NO;
    field.translatesAutoresizingMaskIntoConstraints = NO;
    [field setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
    [field setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    [cell addSubview:field];
  }
  [cell addSubview:icon];
  [NSLayoutConstraint activateConstraints:@[
    [icon.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:2],
    [icon.topAnchor constraintEqualToAnchor:cell.topAnchor constant:2],
    [icon.widthAnchor constraintLessThanOrEqualToConstant:32],
    [icon.heightAnchor constraintLessThanOrEqualToConstant:32],
    [title.topAnchor constraintEqualToAnchor:cell.topAnchor],
    [title.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:8],
    [cell.trailingAnchor constraintEqualToAnchor:title.trailingAnchor constant:2],
    [sequence.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:2],
    [sequence.leadingAnchor constraintEqualToAnchor:title.leadingAnchor],
    [cell.trailingAnchor constraintEqualToAnchor:sequence.trailingAnchor constant:2],
    [cell.bottomAnchor constraintEqualToAnchor:sequence.bottomAnchor constant:2],
  ]];

  cell.imageView = icon;
  cell.textField = title;
  cell.addionalTextField = sequence;
  return cell;
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
  MPExtendedTableCellView *view = [tableView makeViewWithIdentifier:candidate_cell_identifier owner:self];
  if(view == nil) {
    view = [self make_candidate_cell];
  }
  MPAutotypeContext *context = self.candidates[row];
  view.addionalTextField.stringValue = context.maskedEvaluatedCommand;
  view.textField.stringValue = context.entry.title;
  view.imageView.image = context.entry.iconImage;
  return view;
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
  NSTableView *tableView = notification.object;
  if(tableView != self.contextTableView) {
    return;
  }
  self.selectAutotypeContextButton.enabled = (self.contextTableView.selectedRow != -1);
}

#pragma mark Actions
- (void)selectAutotypeContext:(id)sender {
  NSInteger selectedRow = self.contextTableView.selectedRow;
  if(selectedRow >= 0 && (NSUInteger)selectedRow < self.candidates.count) {
    [MPAutotypeDaemon.defaultDaemon selectAutotypeContext:self.candidates[selectedRow] forEnvironment:self.environment];
  }
  else {
    [self cancelSelection:sender]; // cancel since the selection was invalid!
  }
}

- (void)cancelSelection:(id)sender {
  [MPAutotypeDaemon.defaultDaemon cancelAutotypeContextSelectionForEnvironment:self.environment];
}

/*
 * capture_target_window — picture the window Autotype will type into and
 * show it, with its application's icon, above the message. MacPass grabbed
 * it with CGWindowListCreateImage, which macOS 14 deprecates for
 * ScreenCaptureKit; ScreenCaptureKit captures asynchronously, so the view
 * shows the application's icon alone until the picture arrives. Without
 * Screen Recording permission, or when the window is gone, the icon stays.
 *
 * Inputs: none (uses self.environment's window ID)
 * Output: none; sets targetApplicationImageView's image on the main queue.
 */
- (void)capture_target_window {
  CGWindowID window_id = self.environment.windowId;
  MPAutotypeCandidateSelectionViewController * __weak weak_self = self;
  [SCShareableContent getShareableContentExcludingDesktopWindows:YES onScreenWindowsOnly:NO completionHandler:^(SCShareableContent *content, NSError *error) {
    SCWindow *target = nil;
    for(SCWindow *window in content.windows) {
      if(window.windowID == window_id) {
        target = window;
        break;
      }
    }
    if(target == nil) {
      return;
    }
    SCContentFilter *filter = [[SCContentFilter alloc] initWithDesktopIndependentWindow:target];
    SCStreamConfiguration *configuration = [[SCStreamConfiguration alloc] init];
    configuration.width = (size_t)(filter.contentRect.size.width * filter.pointPixelScale);
    configuration.height = (size_t)(filter.contentRect.size.height * filter.pointPixelScale);
    configuration.showsCursor = NO;
    [SCScreenshotManager captureImageWithFilter:filter configuration:configuration completionHandler:^(CGImageRef image, NSError *capture_error) {
      if(image == NULL) {
        return;
      }
      NSImage *window_image = [[NSImage alloc] initWithCGImage:image size:NSZeroSize];
      dispatch_async(dispatch_get_main_queue(), ^{
        MPAutotypeCandidateSelectionViewController *strong_self = weak_self;
        strong_self.targetApplicationImageView.image = [strong_self compose_info_image:window_image];
      });
    }];
  }];
}

/*
 * compose_info_image: — the picture shown above the message: the target
 * window scaled to fit 256 points at the top right, the application's icon
 * at the bottom left over it.
 *
 * Inputs:
 *   window_image — the target window's picture, or nil while it has not
 *                  arrived (or cannot be taken)
 *
 * Output: the composed image; the window's picture alone when the
 * application has no icon, the icon alone when there is no picture.
 */
- (NSImage *)compose_info_image:(NSImage *)window_image {
  static const CGFloat icon_size = 64;
  NSRunningApplication *target_application = [NSRunningApplication runningApplicationWithProcessIdentifier:self.environment.pid];
  NSImage *icon = target_application.icon;
  if(window_image == nil) {
    return icon;
  }
  if(icon == nil) {
    return window_image;
  }

  CGFloat image_width = 256;
  CGFloat image_height = 256;
  if(window_image.size.width > window_image.size.height) {
    image_height = floor(image_width * (window_image.size.height / window_image.size.width));
  }
  else {
    image_width = floor(image_width * (window_image.size.width / window_image.size.height));
  }
  NSSize size = NSMakeSize(MAX(image_width, icon_size), MAX(image_height, icon_size));
  return [NSImage imageWithSize:size flipped:NO drawingHandler:^BOOL(NSRect rect) {
    /* the window at the top right */
    [window_image drawInRect:NSMakeRect(size.width - image_width, size.height - image_height, image_width, image_height)
                    fromRect:NSZeroRect
                   operation:NSCompositingOperationSourceOver
                    fraction:1];
    /* the app icon at the bottom left */
    [icon drawInRect:NSMakeRect(0, 0, icon_size, icon_size)
            fromRect:NSZeroRect
           operation:NSCompositingOperationSourceOver
            fraction:1];
    return YES;
  }];
}

@end
