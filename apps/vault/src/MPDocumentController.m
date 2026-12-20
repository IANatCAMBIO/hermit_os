//
//  MPDocumentController.m
//  MacPass
//
//  Created by Michael Starke on 31.10.14.
//  Copyright (c) 2014 HicknHack Software GmbH. All rights reserved.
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


#import "MPDocumentController.h"
#import "MPSettingsHelper.h"
#import "MPAppDelegate.h"

#import "HNHUi/HNHUi.h"

#import "KeePassKit/KeePassKit.h"
#import "KPKFormat+MPUTIDetection.h"

#import "NSApplication+MPAdditions.h"
#import "keepass_file_types.h"
#import "vault_menu_bar.h"
#import "vault_ui.h"

#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@interface MPDocumentController ()

@property (strong) NSView *accessoryView;
@property (weak) NSButton *allowAllCheckBox;
@property (weak) NSButton *showHiddenCheckBox;

@property (weak) NSOpenPanel *openPanel;

@end

@implementation MPDocumentController

/*
 * reviewUnsavedDocumentsWithAlertTitle:cancellable:delegate:didReviewAllSelector:contextInfo:
 * — Quit (and Close All) asks about each unsaved database in a sheet on its
 * window, and a window hidden into the menu bar cannot show one: bring those
 * windows back first, then review as usual.
 *
 * Inputs: as NSDocumentController's
 * Output: none; the review reports to the delegate as NSDocumentController's.
 */
- (void)reviewUnsavedDocumentsWithAlertTitle:(NSString *)title
                                 cancellable:(BOOL)cancellable
                                    delegate:(id)delegate
                        didReviewAllSelector:(SEL)didReviewAllSelector
                                 contextInfo:(void *)contextInfo {
  [NSApp.mp_delegate.menu_bar show_hidden_windows];
  [super reviewUnsavedDocumentsWithAlertTitle:title
                                  cancellable:cancellable
                                     delegate:delegate
                         didReviewAllSelector:didReviewAllSelector
                                  contextInfo:contextInfo];
}

- (BOOL)hasEditedDocuments {
  MPAppDelegate *delegate = NSApp.mp_delegate;
  if(delegate.isTerminating) {
    // store all open documents once?!
  }
  return [super hasEditedDocuments];
}

/*
 * build_accessory_view — builds the open panel's accessory view (what
 * MacPass's OpenPanelAccessoryView interface file held): "Allow all files"
 * above "Show hidden files", left-aligned to each other, the pair centred.
 *
 * Inputs: none
 * Output: none; sets accessoryView, allowAllCheckBox and showHiddenCheckBox.
 */
- (void)build_accessory_view {
  NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 243, 54)];
  view.autoresizingMask = NSViewMaxXMargin | NSViewMinYMargin;

  NSButton *allow_all = [NSButton checkboxWithTitle:VAULT_UI_STRING(@"OpenPanelAccessoryView", @"tvV-1s-Be3.title", @"Allow all files")
                                             target:self
                                             action:@selector(toggleAllowAllFiles:)];
  NSButton *show_hidden = [NSButton checkboxWithTitle:VAULT_UI_STRING(@"OpenPanelAccessoryView", @"FfY-KA-8IC.title", @"Show hidden files")
                                               target:self
                                               action:@selector(toggleShowHiddenFiles:)];
  allow_all.translatesAutoresizingMaskIntoConstraints = NO;
  show_hidden.translatesAutoresizingMaskIntoConstraints = NO;
  [view addSubview:allow_all];
  [view addSubview:show_hidden];

  [NSLayoutConstraint activateConstraints:@[
    [view.trailingAnchor constraintGreaterThanOrEqualToAnchor:allow_all.trailingAnchor constant:20],
    [allow_all.topAnchor constraintEqualToAnchor:view.topAnchor constant:10],
    [view.trailingAnchor constraintGreaterThanOrEqualToAnchor:show_hidden.trailingAnchor constant:20],
    [show_hidden.topAnchor constraintEqualToAnchor:allow_all.bottomAnchor constant:6],
    [view.centerXAnchor constraintEqualToAnchor:allow_all.centerXAnchor],
    [view.bottomAnchor constraintGreaterThanOrEqualToAnchor:show_hidden.bottomAnchor constant:10],
    [allow_all.leadingAnchor constraintEqualToAnchor:show_hidden.leadingAnchor],
  ]];

  self.accessoryView = view;
  self.allowAllCheckBox = allow_all;
  self.showHiddenCheckBox = show_hidden;
}

/*
 * beginOpenPanel:forTypes:completionHandler: — shows databases only, with
 * the accessory view to allow all files or show hidden ones.
 *
 * Inputs:
 *   openPanel         — the panel AppKit is about to run
 *   inTypes           — the document types AppKit would allow: Vault's
 *                       own only, so they are replaced (see
 *                       keepass_file_types); super sets the panel's
 *                       allowed types from this list
 *   completionHandler — called with the panel's result
 * Output: none
 */
- (void)beginOpenPanel:(NSOpenPanel *)openPanel forTypes:(NSArray *)inTypes completionHandler:(void (^)(NSInteger))completionHandler {
  self.openPanel = openPanel;
  if(!self.accessoryView) {
    [self build_accessory_view];
  }
  self.allowAllCheckBox.state = NSControlStateValueOff;
  self.showHiddenCheckBox.state = NSControlStateValueOff;
  self.openPanel.accessoryView = self.accessoryView;
  NSArray<NSString *> *types = [keepass_file_types() valueForKey:NSStringFromSelector(@selector(identifier))];
  [super beginOpenPanel:openPanel forTypes:types completionHandler:completionHandler];
}

- (void)toggleAllowAllFiles:(id)sender {
  NSButton *button = (NSButton *)sender;
  BOOL allowAllFiles = HNHUIBoolForState(button.state);
  /* Toggle hidden to force a refresh */
  self.openPanel.showsHiddenFiles = !self.openPanel.showsHiddenFiles;
  self.openPanel.allowedContentTypes = allowAllFiles ? @[] : keepass_file_types();
  self.openPanel.showsHiddenFiles = !self.openPanel.showsHiddenFiles;
}

- (void)toggleShowHiddenFiles:(id)sender {
  self.openPanel.showsHiddenFiles = !self.openPanel.showsHiddenFiles;
}

- (NSString *)typeForContentsOfURL:(NSURL *)url error:(NSError *__autoreleasing *)outError {
  NSString *detectedType = [[KPKFormat sharedFormat] typeForContentOfURL:url];
  if(nil != detectedType) {
    return detectedType;
  }
  return [super typeForContentsOfURL:url error:outError];
}

- (void)addDocument:(NSDocument *)document {
  [((MPAppDelegate *)NSApp.delegate) hideWelcomeWindow];
  [super addDocument:document];
}

- (void)removeDocument:(NSDocument *)document {
  MPAppDelegate *appDelegate = (MPAppDelegate *)NSApp.delegate;
  if(appDelegate.isTerminating) {
    if(document.fileURL.isFileURL) {
      [[NSUserDefaults standardUserDefaults] setObject:document.fileURL.absoluteString forKey:kMPSettingsKeyLastDatabasePath];
    }
  }
  [super removeDocument:document];
}

- (BOOL)reopenLastDocument {
  if(self.documents.count > 0) {
    return YES; // The document is already open
  }
  NSURL *documentUrl = nil;
  if(self.recentDocumentURLs.count > 0) {
    documentUrl = self.recentDocumentURLs.firstObject;
  }
  else {
    NSString *lastPath = [NSUserDefaults.standardUserDefaults stringForKey:kMPSettingsKeyLastDatabasePath];
    documentUrl = [NSURL URLWithString:lastPath];
    NSError *error;
    if(![documentUrl checkResourceIsReachableAndReturnError:&error]) {
      [NSUserDefaults.standardUserDefaults removeObjectForKey:kMPSettingsKeyLastDatabasePath];
      documentUrl = nil;
    }
  }
  BOOL isFileURL = documentUrl.fileURL;
  if(isFileURL) {
    [self openDocumentWithContentsOfURL:documentUrl
                                display:YES
                      completionHandler:^(NSDocument *document, BOOL documentWasAlreadyOpen, NSError *error) {
                        
                        if(error != nil){
                          NSAlert *alert = [[NSAlert alloc] init];
                          alert.messageText = NSLocalizedString(@"FILE_OPEN_ERROR", "Error while reopening last known documents");
                          alert.informativeText = error.localizedDescription;
                          alert.alertStyle = NSAlertStyleCritical;
                          [alert runModal];
                        }
                        
                        if(document == nil){
                          [(MPAppDelegate *)NSApp.delegate showWelcomeWindow];
                        }
                      }];
  }
  return isFileURL;
}

@end
