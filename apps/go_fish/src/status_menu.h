/* status_menu.h — the hook in the menu bar and its menu. */
#pragma once

#import <Cocoa/Cocoa.h>

/*
 * Put the hook in the menu bar, with its menu, and load the settings. Once, at
 * launch.
 */
void install_status_item(void);
