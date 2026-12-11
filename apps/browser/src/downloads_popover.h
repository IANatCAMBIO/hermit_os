/*
 * downloads_popover — ⋯ ▸ Show Downloads (⌥⌘J): a popover listing
 * the recent downloads (downloads.h), newest first, a row each with the
 * file's name over when it landed and its size, then a magnifying
 * glass ("Show in Files") that selects the file in the Files app and an
 * play button ("Open") that opens the file; at the bottom one link
 * opens the Downloads folder there and Clear empties the list (the files
 * stay).  With nothing downloaded yet it says so.
 */

#import <Cocoa/Cocoa.h>

/*
 * browser_downloads_popover — the popover, built from the record as it
 * stands when made: make a new one for each showing.  Transient: it
 * closes on a click elsewhere, and after a link is followed.
 */
@interface browser_downloads_popover : NSPopover
@end

/*
 * browser_downloads_folder — the user's Downloads folder, where downloads
 * land.
 *
 * Output:
 *   its URL, or nil when the system cannot name it.
 */
NSURL *browser_downloads_folder(void);
