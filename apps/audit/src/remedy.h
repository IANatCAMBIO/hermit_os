/*
 * remedy.h — what the button of an issue does about it.  These are all there
 * are: neither Claude nor anything read on the Mac can add another.
 *
 * What is taken away is set aside, not deleted: the user's own files go to
 * the Trash, the system's to a folder only root can open (REMEDY_KEPT).
 */
#import <Foundation/Foundation.h>

/* Under it a folder for each time, and in that the file at its own path. */
#define REMEDY_KEPT "/Library/Application Support/Hermit OS Audit Set Aside"

typedef NS_ENUM(NSInteger, remedy_kind) {
    remedy_steps,               /* only the user can: copy the command to type       */
    remedy_open,                /* open the page of System Settings                  */
    remedy_admin,               /* run a command as root                             */
    remedy_trash,               /* put one of the user's files or apps in the Trash  */
};

@interface remedy : NSObject
@property (nonatomic, readonly) remedy_kind kind;
@property (nonatomic, readonly, copy) NSString *subject;    /* the command, address or path     */
@property (nonatomic, readonly, copy) NSString *button;
@property (nonatomic, readonly, copy) NSString *effect;     /* what it does and how to undo it  */
@end

/*
 * remedy_type — a command only the user can type.
 *
 * Inputs:
 *   command — the command
 *   effect  — where to type it, and what it does
 *
 * Output: the remedy.
 */
remedy *remedy_type(NSString *command, NSString *effect);

/*
 * remedy_settings — a page of System Settings.
 *
 * Inputs:
 *   page   — its identifier
 *   effect — what to do there
 *
 * Output: the remedy.
 */
remedy *remedy_settings(NSString *page, NSString *effect);

/*
 * remedy_run — a command of Audit's own, run as root.
 *
 * Inputs:
 *   button  — the button's title
 *   command — for /bin/sh; whatever was read on the Mac has to be quoted
 *   effect  — what it does
 *
 * Output: the remedy.
 */
remedy *remedy_run(NSString *button, NSString *command, NSString *effect);

/*
 * remedy_set_aside — take a file out of its place.
 *
 * Inputs:
 *   path   — the file: with one in a LaunchDaemons or LaunchAgents folder the
 *            job is stopped too
 *   effect — what that means, a sentence; how to undo it is added
 *
 * Output: the remedy.
 */
remedy *remedy_set_aside(NSString *path, NSString *effect);

/*
 * remedy_discard — put an app or a file in the Trash.
 *
 * Inputs:
 *   path   — it
 *   effect — what that means, a sentence; how to undo it is added
 *
 * Output: the remedy.
 */
remedy *remedy_discard(NSString *path, NSString *effect);

/*
 * remedy_drop_cron — remove a user's scheduled jobs, keeping a copy.
 *
 * Inputs:
 *   user — whose
 *
 * Output: the remedy.
 */
remedy *remedy_drop_cron(NSString *user);

/*
 * remedy_drop_host — take a line out of /etc/hosts, keeping a copy.
 *
 * Inputs:
 *   line — the whole line
 *
 * Output: the remedy.
 */
remedy *remedy_drop_host(NSString *line);

/*
 * remedy_restore — put macOS's own copy of a file of /etc back, keeping a
 * copy of the one there is.
 *
 * Inputs:
 *   path     — the file
 *   original — macOS's
 *   check    — a command that has to accept the original first; quoted
 *   mode     — the file's permissions, in octal
 *
 * Output: the remedy.
 */
remedy *remedy_restore(NSString *path, NSString *original, NSString *check, NSString *mode);

/*
 * remedy_stop_service — turn off one of macOS's own services.
 *
 * Inputs:
 *   label  — its launchd label
 *   effect — what that means
 *
 * Output: the remedy.
 */
remedy *remedy_stop_service(NSString *label, NSString *effect);

/*
 * remedy_own_file — do what a remedy_trash says.  Not on the main thread.
 *
 * Inputs:
 *   path — its subject
 *
 * Output: nil, or why it could not be done.
 */
NSString *remedy_own_file(NSString *path);
