#import <Cocoa/Cocoa.h>
#import "dir_listing.h"
#import "shared_ui.h"

/*
 * grid_view — the file list's grid: a card per item, a thumbnail for an
 * image and the item's icon for anything else, its name underneath.
 * FilesBrowserView owns the rows, the selection and every command; what is
 * here only shows them. Main thread only.
 */

/* Edge length, in points, of the square a card shows its picture in. */
extern const CGFloat files_grid_picture_size;

/*
 * files_grid_view — the grid. A plain click selects its item as the button
 * goes down, as the table does, and the keys a grid has no use for (letters,
 * Space) go to key_handler.
 */
@interface files_grid_view : shared_grid

/*
 * init_with_frame: — a grid laid out in cards, allowing multiple selection,
 * dragging files out and dropping them in. The caller sets dataSource,
 * delegate and the handlers.
 *
 * Inputs:
 *   frame — initial frame
 *
 * Output: the grid.
 */
- (instancetype)init_with_frame:(NSRect)frame;

/* select_handler — called on the mouse-down that selected an item, which
 * NSCollectionView does not report to its delegate. */
@property (nonatomic, copy) void (^select_handler)(void);

/* key_handler — given every key-down but the arrows, the paging keys and
 * Return, which the grid handles itself. */
@property (nonatomic, copy) void (^key_handler)(NSEvent *event);

/*
 * card_for: — the reused or new card of one place in the grid, showing item.
 *
 * Inputs:
 *   path — the place, as given to the data source
 *   item — the item to show there
 *   icon — its icon: what a card shows for anything but an image, and for
 *          an image until its thumbnail is ready, or if it has none
 *
 * Output: the card; its textField is the name (for an inline rename) and
 *         its imageView the picture.
 */
- (NSCollectionViewItem *)card_for:(NSIndexPath *)path item:(files_item *)item icon:(NSImage *)icon;

@end
