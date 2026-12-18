//
//  MPSettingsController.m
//  MacPass
//
//  Created by Michael Starke on 23.07.12.
//  Copyright (c) 2012 HicknHack Software GmbH. All rights reserved.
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

#import "MPPreferencesWindowController.h"

#import "MPPreferencesTab.h"

#import "MPGeneralPreferencesController.h"
#import "MPIntegrationPreferencesController.h"
#import "MPWorkflowPreferencesController.h"
#import "MPPluginPreferencesController.h"
#import "MPSecurityPreferencesController.h"

/* The tabs, in the row's order: the controller, the tile's symbol and
 * colour, and whether its pane stretches (Plugins' table takes a taller
 * window). Indexed by MPPreferencesTab. */
typedef struct {
  Class (*controller)(void);
  NSString *symbol;
  NSColor *(*colour)(void);
  BOOL stretches;
} preferences_tab_spec;

static Class general_class(void)     { return MPGeneralPreferencesController.class; }
static Class security_class(void)    { return MPSecurityPreferencesController.class; }
static Class integration_class(void) { return MPIntegrationPreferencesController.class; }
static Class workflow_class(void)    { return MPWorkflowPreferencesController.class; }
static Class plugins_class(void)     { return MPPluginPreferencesController.class; }
static NSColor *blue(void)   { return NSColor.systemBlueColor; }
static NSColor *red(void)    { return NSColor.systemRedColor; }
static NSColor *purple(void) { return NSColor.systemPurpleColor; }
static NSColor *green(void)  { return NSColor.systemGreenColor; }
static NSColor *orange(void) { return NSColor.systemOrangeColor; }

static const preferences_tab_spec preferences_tabs[] = {
  [MPPreferencesTabGeneral]     = { general_class,     @"gearshape",             blue,   NO  },
  [MPPreferencesTabSecurity]    = { security_class,    @"lock.shield",           red,    NO  },
  [MPPreferencesTabIntegration] = { integration_class, @"keyboard",              purple, NO  },
  [MPPreferencesTabWorkflow]    = { workflow_class,    @"arrow.triangle.branch", green,  NO  },
  [MPPreferencesTabPlugins]     = { plugins_class,     @"puzzlepiece.extension", orange, YES },
};

@interface MPPreferencesWindowController ()
@property (copy) NSArray<NSViewController<MPPreferencesTab> *> *controllers;   /* indexed by MPPreferencesTab */
@end

@implementation MPPreferencesWindowController

/*
 * init — the preferences window: the apps' Settings window
 * (shared_settings.h), one section per preferences tab, each the view of
 * its MacPass tab controller (which keeps its own layout and margins).
 *
 * Inputs: none
 * Output: the controller.
 */
- (instancetype)init {
  self = [super init];
  if(self) {
    NSMutableArray<NSViewController<MPPreferencesTab> *> *controllers = [NSMutableArray array];
    NSMutableArray<shared_settings_section *> *sections = [NSMutableArray array];
    for(size_t i = 0; i < sizeof preferences_tabs / sizeof *preferences_tabs; i++) {
      NSViewController<MPPreferencesTab> *controller = [[preferences_tabs[i].controller() alloc] init];
      [controllers addObject:controller];
      [sections addObject:[[shared_settings_section alloc] init_with_ident:controller.identifier
                                                                     label:controller.label
                                                                    symbol:preferences_tabs[i].symbol
                                                                    colour:preferences_tabs[i].colour()
                                                                      pane:controller.view
                                                                 stretches:preferences_tabs[i].stretches]];
    }
    self.controllers = controllers;
    [self install_sections:sections];
  }
  return self;
}

/*
 * showPreferencesTab: — bring the window up on one tab.
 *
 * Inputs:
 *   tab — the tab
 *
 * Output: none.
 */
- (void)showPreferencesTab:(MPPreferencesTab)tab {
  NSUInteger index = tab < self.controllers.count ? tab : MPPreferencesTabGeneral;
  [self show_section:self.controllers[index].identifier];
  [self showWindow:nil];
  [self.window makeKeyAndOrderFront:nil];
}

/*
 * section_shown: — a tab's pane went into the window: let its controller
 * bring it up to date (the autotype hotkey, the browser list).
 *
 * Inputs:
 *   ident — the tab's identifier
 *
 * Output: none.
 */
- (void)section_shown:(NSString *)ident {
  for(NSViewController<MPPreferencesTab> *controller in self.controllers) {
    if([controller.identifier isEqualToString:ident] && [controller respondsToSelector:@selector(willShowTab)]) {
      [controller willShowTab];
    }
  }
}

@end

NSBox *
preferences_box(NSString *title)
{
  /* Lay the box out once at a known size to learn where NSBox puts its
     content (title, border and margins), then pin a content view of our
     own at those insets with constraints. NSBox places its own content
     view by frame, so constraints inside that view could never size the
     box; inside this one they do. */
  NSRect probe = NSMakeRect(0, 0, 400, 400);
  NSBox *box = [[NSBox alloc] initWithFrame:probe];
  if(title == nil) {
    box.titlePosition = NSNoTitle;
  }
  else {
    box.title = title;
  }
  [box sizeToFit];
  box.frame = probe;
  NSRect inner = box.contentView.frame;
  CGFloat bottom = box.isFlipped ? NSHeight(probe) - NSMaxY(inner) : NSMinY(inner);
  CGFloat top = NSHeight(probe) - NSHeight(inner) - bottom;

  NSView *content = [[NSView alloc] init];
  box.contentView = content;
  box.translatesAutoresizingMaskIntoConstraints = NO;
  content.translatesAutoresizingMaskIntoConstraints = NO;
  [NSLayoutConstraint activateConstraints:@[
    [content.topAnchor constraintEqualToAnchor:box.topAnchor constant:top],
    [content.leadingAnchor constraintEqualToAnchor:box.leadingAnchor constant:NSMinX(inner)],
    [box.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:NSWidth(probe) - NSMaxX(inner)],
    [box.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:bottom],
  ]];
  return box;
}

NSButton *
preferences_checkbox(NSString *title)
{
  NSButton *button = [NSButton checkboxWithTitle:title target:nil action:NULL];
  button.translatesAutoresizingMaskIntoConstraints = NO;
  return button;
}
