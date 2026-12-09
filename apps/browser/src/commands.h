/*
 * commands — THE table of Browser's commands (commands.m), installed into
 * shared_commands.h at launch, which is the one way they are dispatched
 * and validated: menu items, toolbar items and context-menu items are all
 * made FROM the table, so a command's title, shortcut, icon and tooltip
 * exist once.
 *
 * Two scopes.  App-scope commands (About, Settings, Help, New Window, New
 * Private Window, Show Library, Clear History) target the app delegate's
 * run_app_command:, and work whichever window is key.  Window-scope
 * commands (everything that acts on a page or a tab: New Tab, Reload,
 * Back, Bookmark This Page, Find, Zoom, the content-blocker switch for
 * this site) have no target: AppKit sends run_command: up the responder
 * chain to the key window's controller, which disables an item when it
 * has no page for it.
 *
 * A toggling command's title, icon and tooltip name what a click WILL DO
 * ("Allow Ads on This Site" while they are blocked); the table holds its
 * first face and the handler's validate supplies the other.
 */

#import "shared_commands.h"

/*
 * browser_commands_install — install the table.  Once, at launch, before
 * any item is made from it.
 */
void browser_commands_install(void);
