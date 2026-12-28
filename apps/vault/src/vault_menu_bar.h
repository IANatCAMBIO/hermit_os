/*
 * vault_menu_bar.h — Vault in the menu bar.
 *
 * With Settings ▸ General ▸ "Keep Vault in the menu bar" on (the default)
 * the chest sits in the menu bar, Minimize hides a window into it instead
 * of the Dock, and while no window is open Vault leaves the Dock and ⌘Tab
 * (an accessory app), as Wazir does. A click on the chest hides Vault's
 * windows, or brings them back in front; a right or ⌃ click opens its
 * menu. With the setting off Vault is an ordinary Dock app and Minimize
 * goes to the Dock.
 */

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface vault_menu_bar : NSObject <NSMenuItemValidation>

/* The chest in the menu bar; nil while the setting is off. */
@property (nonatomic, strong, readonly, nullable) NSStatusItem *status_item;

/*
 * start — follow the setting from now on: put the chest in the menu bar
 * when it is on, and watch the app's windows to take over their Minimize
 * buttons and decide whether Vault belongs in the Dock. Call once, when
 * the app has finished launching.
 */
- (void)start;

/*
 * minimize_window: — Minimize, from a window's yellow button or the
 * Window menu's Minimize (⌘M): with the setting on, the window is hidden
 * into the menu bar; off, it goes to the Dock as usual. A window with a
 * sheet open stays, as the sheet is waiting on an answer.
 *
 * Inputs:
 *   sender — the window's Minimize button (that window), or a menu item
 *            (the main window, else the key window)
 */
- (IBAction)minimize_window:(nullable id)sender;

/*
 * hide_closing_window: — a database's window is about to close: with
 * "Keep databases unlocked in the menu bar when their window is closed"
 * (Settings ▸ Security) and the menu bar setting both on, hide it into
 * the menu bar instead, so its database stays open and unlocked. Only a
 * window with an unlocked database saved to a file is kept: a locked one
 * loses nothing by closing, and a new one has to be asked about. A window
 * with a sheet open is left to AppKit.
 *
 * Inputs:
 *   window — the window
 *
 * Output: YES when it was hidden, and so must not close.
 */
- (BOOL)hide_closing_window:(NSWindow *)window;

/*
 * show_vault: — bring Vault to the front of every app: the windows hidden
 * into the menu bar and the open ones, else one from the Dock; with none,
 * what clicking the Dock icon does (the last database or the welcome
 * window).
 *
 * Inputs:
 *   sender — unused
 */
- (IBAction)show_vault:(nullable id)sender;

/*
 * show_hidden_windows — put the windows hidden into the menu bar back on
 * screen, the last one hidden in front. Needed before anything that shows
 * a sheet on a document's window, such as asking to save on Quit.
 */
- (void)show_hidden_windows;

@end

NS_ASSUME_NONNULL_END
