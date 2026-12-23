// settings_window.h — Settings.
#pragma once

#import <Cocoa/Cocoa.h>
#import "shared_settings.h"

@interface GFSettingsWindowController : shared_settings_window
    <NSTableViewDataSource, NSTableViewDelegate>
@property (nonatomic, strong) NSButton      *bootCheck;
@property (nonatomic, strong) NSButton      *windowlessCheck;
@property (nonatomic, strong) NSButton      *minimizedLastCheck;
@property (nonatomic, strong) NSButton      *focusCheck;
@property (nonatomic, strong) NSButton      *tileCheck;
@property (nonatomic, strong) NSPopUpButton *hotkeyPopup;
@property (nonatomic, strong) NSPopUpButton *delayPopup;
// Override-rules UI
@property (nonatomic, strong) NSButton      *overrideEnableCheck;
@property (nonatomic, strong) NSScrollView  *overrideScrollView;
@property (nonatomic, strong) NSTableView   *overrideTable;
@property (nonatomic, strong) NSButton      *overrideRemoveBtn;
@property (nonatomic, strong) NSMutableArray<NSMutableDictionary *> *overrideData;
@property (nonatomic, assign) BOOL           allowNextEdit;
- (void)showSettings:(id)sender;
@end

// The one Settings window, made with the status item.
extern GFSettingsWindowController *gSettingsController;
