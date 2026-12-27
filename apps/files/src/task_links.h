/*
 * task_links.h — the files attached to tasks in the Tasks app.  Tasks keeps
 * the path of each in the shared Hermit OS database; what Files moves or
 * renames, it corrects there, so the task still opens the file.
 */
#import <Foundation/Foundation.h>

/*
 * task_links_moved — have tasks' attachments follow items that have moved:
 * the items themselves and anything inside them. Without a shared database
 * nothing is done; a failure is logged, since the move itself is good.
 * May wait for another app's write: call off the main thread.
 *
 * Inputs:
 *   from — where each item was, in the order they were moved
 *   to   — where each is now, parallel to from
 */
void task_links_moved(NSArray<NSURL *> *from, NSArray<NSURL *> *to);
