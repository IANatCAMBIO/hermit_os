/*
 * manager_offer — a new database and Hermit OS Database Manager: where
 * Vault offers to save it, and whether the manager is to look after it.
 *
 * The manager (apps/hermit_db) checks and backs up one KeePass file. Vault
 * never records which: it asks the user, then has the manager open the
 * file, and the manager checks it and takes it on, or says why not.
 */

#import <Cocoa/Cocoa.h>

/*
 * manager_offer_folder — the folder the save panel starts in for a database
 * that has no file yet: the one the shared database is in,
 * ~/Library/Application Support/Hermit OS unless the user moved it.
 *
 * Output: the folder, or nil when it cannot be told.
 */
NSURL *manager_offer_folder(void);

/*
 * manager_offer_managed — the file the manager looks after now.
 *
 * Output: its path, or nil when there is none or it cannot be read.
 */
NSString *manager_offer_managed(void);

/*
 * manager_offer_question — the question whether the manager is to look
 * after a file. Its first button means yes. When that would take the
 * manager off another file, the question says so and Return means no.
 *
 * Inputs:
 *   url     — the file
 *   managed — the file looked after now, or nil
 *
 * Output: the alert, or nil when it is that file already.
 */
NSAlert *manager_offer_question(NSURL *url, NSString *managed);

/*
 * manager_offer_file — ask, and on a yes hand the file to the manager,
 * which is started if it is not running. Asks nothing when the manager is
 * not installed. Modal, so that closing the window or quitting, which may
 * be why the database was saved, waits for the answer.
 *
 * Inputs:
 *   url — the file just created
 */
void manager_offer_file(NSURL *url);
