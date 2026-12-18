//
//  MPWelcomeWindowViewController.m
//  MacPass
//
//  Created by Michael Starke on 28.09.18.
//  Copyright © 2018 HicknHack Software GmbH. All rights reserved.
//

#import "MPWelcomeViewController.h"
#import "MPConstants.h"
#import "vault_ui.h"
#import "shared_ui.h"

#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#define WELCOME_STRING(key, english) VAULT_UI_STRING(@"WelcomeView", key, english)

static NSUserInterfaceItemIdentifier const recent_column_identifier = @"RecentDocument";

@interface MPWelcomeViewController ()

@property (strong) SharedTable *tableView;

@end

@implementation MPWelcomeViewController

/*
 * loadView — builds the welcome view MacPass's WelcomeView interface file
 * held: on the left, centred, the app's icon, "Welcome to Vault" and the
 * Open Database and Create Database buttons; on the right, a 200 point
 * wide list of the recent documents, a double-click (or Return) opening
 * one.
 *
 * Inputs: none
 * Output: none; sets self.view and self.tableView.
 */
- (void)loadView {
  NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 600, 302)];
  view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;

  NSView *buttonsHolder = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 401, 302)];
  buttonsHolder.translatesAutoresizingMaskIntoConstraints = NO;
  [view addSubview:buttonsHolder];

  NSImageView *iconView = shared_ui_image_view(shared_ui_app_icon(@"app_icon.icns", 128), 128, 128);
  iconView.refusesFirstResponder = YES;
  NSTextField *welcomeLabel = [NSTextField labelWithString:WELCOME_STRING(@"zdv-z8-khG.title", @"Welcome to Vault")];
  welcomeLabel.font = [NSFont systemFontOfSize:24];
  welcomeLabel.lineBreakMode = NSLineBreakByClipping;
  [welcomeLabel setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  NSButton *openButton = [NSButton buttonWithTitle:WELCOME_STRING(@"Jj3-zy-gaz.title", @"Open Database…")
                                            target:nil
                                            action:@selector(openDatabase:)];
  NSButton *createButton = [NSButton buttonWithTitle:WELCOME_STRING(@"Vxx-Ql-eI5.title", @"Create Database")
                                              target:nil
                                              action:@selector(createNewDatabase:)];
  NSStackView *stack = [NSStackView stackViewWithViews:@[iconView, welcomeLabel, openButton, createButton]];
  stack.translatesAutoresizingMaskIntoConstraints = NO;
  stack.orientation = NSUserInterfaceLayoutOrientationVertical;
  stack.alignment = NSLayoutAttributeCenterX;
  [stack setHuggingPriority:NSLayoutPriorityDefaultLow - 0.00001 forOrientation:NSLayoutConstraintOrientationHorizontal];
  [stack setHuggingPriority:NSLayoutPriorityDefaultLow - 0.00001 forOrientation:NSLayoutConstraintOrientationVertical];
  [buttonsHolder addSubview:stack];

  SharedTable *tableView = [[SharedTable alloc] initWithFrame:NSMakeRect(0, 0, 198, 302)];
  tableView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  tableView.headerView = nil;
  tableView.allowsExpansionToolTips = YES;
  tableView.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
  tableView.allowsColumnReordering = NO;
  tableView.allowsColumnResizing = NO;
  tableView.allowsMultipleSelection = NO;
  tableView.autosaveTableColumns = NO;
  tableView.rowHeight = 38;
  tableView.rowSizeStyle = NSTableViewRowSizeStyleCustom;
  tableView.intercellSpacing = NSMakeSize(3, 2);
  tableView.backgroundColor = NSColor.controlBackgroundColor;
  tableView.gridColor = NSColor.gridColor;
  NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:recent_column_identifier];
  column.width = 195;
  column.minWidth = 40;
  column.maxWidth = 1000;
  column.resizingMask = NSTableColumnAutoresizingMask | NSTableColumnUserResizingMask;
  [tableView addTableColumn:column];
  tableView.dataSource = self;
  tableView.delegate = self;
  tableView.target = self;
  tableView.doubleAction = @selector(openRecentURL:);

  NSScrollView *scrollView = [[NSScrollView alloc] initWithFrame:NSMakeRect(401, -1, 200, 304)];
  scrollView.translatesAutoresizingMaskIntoConstraints = NO;
  scrollView.autohidesScrollers = YES;
  scrollView.hasVerticalScroller = YES;
  scrollView.usesPredominantAxisScrolling = NO;
  scrollView.verticalLineScroll = 40;
  scrollView.horizontalLineScroll = 40;
  scrollView.verticalPageScroll = 10;
  scrollView.horizontalPageScroll = 10;
  scrollView.documentView = tableView;
  [view addSubview:scrollView];

  [NSLayoutConstraint activateConstraints:@[
    [stack.centerXAnchor constraintEqualToAnchor:buttonsHolder.centerXAnchor],
    [stack.centerYAnchor constraintEqualToAnchor:buttonsHolder.centerYAnchor],
    [buttonsHolder.widthAnchor constraintGreaterThanOrEqualToConstant:300],
    [scrollView.widthAnchor constraintEqualToConstant:200],
    [view.bottomAnchor constraintEqualToAnchor:scrollView.bottomAnchor constant:-1],
    [scrollView.topAnchor constraintEqualToAnchor:view.topAnchor constant:-1],
    [buttonsHolder.topAnchor constraintEqualToAnchor:view.topAnchor],
    [view.trailingAnchor constraintEqualToAnchor:scrollView.trailingAnchor constant:-1],
    [buttonsHolder.leadingAnchor constraintEqualToAnchor:view.leadingAnchor],
    [scrollView.leadingAnchor constraintEqualToAnchor:buttonsHolder.trailingAnchor],
    [view.bottomAnchor constraintEqualToAnchor:buttonsHolder.bottomAnchor],
  ]];

  self.tableView = tableView;
  self.view = view;
}

/*
 * make_recent_cell_view — the cell of a recent document (the WelcomeView
 * interface file's prototype): a 32 point icon 2 points in, its name 7
 * points to its right, both centred vertically.
 *
 * Inputs: none
 * Output: the cell view, identified for reuse by the column's identifier.
 */
- (NSTableCellView *)make_recent_cell_view {
  NSTableCellView *cell = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 195, 38)];
  cell.identifier = recent_column_identifier;
  NSImageView *imageView = shared_ui_image_view([NSImage imageNamed:NSImageNameActionTemplate], 32, 32);
  imageView.refusesFirstResponder = YES;
  [imageView setContentHuggingPriority:251 forOrientation:NSLayoutConstraintOrientationHorizontal];
  [imageView setContentHuggingPriority:251 forOrientation:NSLayoutConstraintOrientationVertical];
  NSTextField *textField = [NSTextField labelWithString:WELCOME_STRING(@"vzM-ly-CYn.title", @"Table View Cell")];
  textField.translatesAutoresizingMaskIntoConstraints = NO;
  textField.lineBreakMode = NSLineBreakByTruncatingTail;
  textField.allowsExpansionToolTips = YES;
  [textField setContentHuggingPriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationVertical];
  [textField setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
  [cell addSubview:imageView];
  [cell addSubview:textField];
  [NSLayoutConstraint activateConstraints:@[
    [textField.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
    [textField.leadingAnchor constraintEqualToAnchor:imageView.trailingAnchor constant:7],
    [imageView.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:2],
    [imageView.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
    [cell.trailingAnchor constraintEqualToAnchor:textField.trailingAnchor constant:2],
  ]];
  cell.imageView = imageView;
  cell.textField = textField;
  return cell;
}

- (void)viewWillAppear {
  [super viewWillAppear];
  [self.tableView reloadData];
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
  return MAX(1, (NSInteger)NSDocumentController.sharedDocumentController.recentDocumentURLs.count);
}

- (nullable NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(nullable NSTableColumn *)tableColumn row:(NSInteger)row {
  NSTableCellView *view = [tableView makeViewWithIdentifier:tableColumn.identifier owner:self];
  if(!view) {
    view = [self make_recent_cell_view];
  }
  NSArray<NSURL *> *recentURLS = NSDocumentController.sharedDocumentController.recentDocumentURLs;
  if(row > -1 && row < (NSInteger)recentURLS.count) {
    NSURL *url = recentURLS[row];
    view.textField.enabled = YES;
    view.imageView.enabled = YES;
    view.textField.stringValue = url.lastPathComponent;
    view.imageView.image = [NSWorkspace.sharedWorkspace iconForFile:url.path];
  }
  else {
    view.textField.enabled = NO;
    view.imageView.enabled = NO;
    view.textField.stringValue = NSLocalizedString(@"WELCOME_WINDOW_NO_RECENT_DOCUMENTS", "Text displayed when no recent documents can be displayed in");
    view.imageView.image = [NSWorkspace.sharedWorkspace iconForContentType:[UTType typeWithIdentifier:MPKdbxDocumentUTI]];
  }
  return view;
}

- (BOOL)tableView:(NSTableView *)tableView shouldSelectRow:(NSInteger)row {
  return (NSDocumentController.sharedDocumentController.recentDocumentURLs.count > 0);
}

- (IBAction)openRecentURL:(id)sender {
  NSInteger clicked = (NSInteger)shared_ui_activated_rows(self.tableView).firstIndex;
  NSArray <NSURL *> *recentURLS = NSDocumentController.sharedDocumentController.recentDocumentURLs;
  if(clicked > -1 && clicked < (NSInteger)recentURLS.count) {
    [NSDocumentController.sharedDocumentController openDocumentWithContentsOfURL:recentURLS[clicked]
                                                                         display:YES
                                                               completionHandler:^(NSDocument * _Nullable document, BOOL documentWasAlreadyOpen, NSError * _Nullable error) {}];
  }
}

@end
