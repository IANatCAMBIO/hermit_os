/*
 * program_files.h — a program's app, name and icon, from its path.
 */
#import <Cocoa/Cocoa.h>

/*
 * program_app — the app a program belongs to: the outermost, so that an app's
 * helpers count as the app.
 *
 * Inputs:
 *   path — the program's file, or anything else on the disk
 *
 * Output:
 *   the app's bundle; the path itself when it is in none.
 */
NSString *program_app(NSString *path);

/*
 * program_name — what to call it.
 *
 * Inputs:
 *   path — an app or a program's file
 *
 * Output:
 *   its name without ".app"; for a file named only by its version
 *   ("claude/versions/2.1.337"), the name of the folder that is not.
 */
NSString *program_name(NSString *path);

/*
 * program_icon — its icon at a table's size.  Reads the disk: never on the
 * main thread.
 *
 * Inputs:
 *   path — an app, a program's file or a folder
 *
 * Output:
 *   the icon.
 */
NSImage *program_icon(NSString *path);
