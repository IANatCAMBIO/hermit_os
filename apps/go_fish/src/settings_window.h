/* settings_window.h — Settings. */
#pragma once

#import <Cocoa/Cocoa.h>
#import "shared_settings.h"

@interface gf_settings_window_controller : shared_settings_window
    <NSTableViewDataSource, NSTableViewDelegate>
@property (nonatomic, strong) NSButton      *boot_check;
@property (nonatomic, strong) NSButton      *windowless_check;
@property (nonatomic, strong) NSButton      *minimized_last_check;
@property (nonatomic, strong) NSButton      *focus_check;
@property (nonatomic, strong) NSButton      *tile_check;
@property (nonatomic, strong) NSPopUpButton *hotkey_popup;
@property (nonatomic, strong) NSPopUpButton *delay_popup;
/* Override-rules UI */
@property (nonatomic, strong) NSButton      *override_enable_check;
@property (nonatomic, strong) NSScrollView  *override_scroll_view;
@property (nonatomic, strong) NSTableView   *override_table;
@property (nonatomic, strong) NSButton      *override_remove_btn;
@property (nonatomic, strong) NSMutableArray<NSMutableDictionary *> *override_data;
@property (nonatomic, assign) BOOL           allow_next_edit;
- (void)show_settings:(id)sender;
@end

/* The one Settings window, made with the status item. */
extern gf_settings_window_controller *g_settings_controller;
