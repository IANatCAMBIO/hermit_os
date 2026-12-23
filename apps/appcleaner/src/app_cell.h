/*
 * app_cell.h — a row of the app list: the icon, the name over the path, and a
 * trash button.
 */
#import <Cocoa/Cocoa.h>

@interface app_cell : NSTableCellView
@property (strong, readonly) NSButton *trash_button;
@property (strong, readonly) NSTextField *path_field;
@end
