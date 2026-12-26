/*
 * drive_pane.h — the window's list: every drive, and how it is mounted.
 */
#import "drive_library.h"
#import "shared_list_pane.h"

/* Its rows are drive_records. */
@interface drive_pane : shared_list_pane
- (instancetype)init;

/*
 * summary — the drives in a line, for the status bar.
 *
 * Output: e.g. "4 drives, 2 mounted".
 */
- (NSString *)summary;
@end
