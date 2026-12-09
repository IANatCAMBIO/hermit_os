/*
 * app_delegate — the application: it opens the shared database, builds the
 * menu bar, keeps the context (store, content blocker, plugins), the
 * library and settings windows, opens the first tab, polls the database
 * for other apps' changes, and runs the app-scope commands.
 */

#import <Cocoa/Cocoa.h>

#import "ui_util.h"

@interface browser_app_delegate : NSObject <NSApplicationDelegate>

/* The store, content blocker and plugins, made at launch.  Settable so the
 * UI check can give a delegate a context without launching the app.       */
@property (nonatomic, strong) browser_context *context;

/*
 * build_menu_bar — the whole menu bar, in code, installed as NSApp's main
 * menu: every command in the command table has an item in one of its
 * menus.  Public so the UI check can build it and verify that.
 */
- (void)build_menu_bar;

/*
 * open_url:new_tab: — open a URL in the front window: in its current tab,
 * or in a new tab in front of it; in a new window when none is open.
 *
 * Inputs:
 *   url     — the URL
 *   new_tab — YES for a new tab
 */
- (void)open_url:(NSURL *)url new_tab:(BOOL)new_tab;

@end
