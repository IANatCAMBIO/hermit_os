/*
 * trash.m — moving files to the Trash, as the user and, for what the user may
 * not touch, as root.
 */
#import "trash.h"

#import "shared_subprocess.h"

#include <unistd.h>

#include "util.h"

/*
 * unload_agent — stop a launch agent that is about to lose its file, so that
 * it does not run on, and start its program again, until the next log-out.
 *
 * Inputs:
 *   path — any path; one that is not a launch agent's plist is left alone
 */
static void
unload_agent(NSString *path)
{
    if (![path.stringByDeletingLastPathComponent.lastPathComponent isEqualToString:@"LaunchAgents"] ||
        ![path.pathExtension isEqualToString:@"plist"]) {
        return;
    }
    NSString *domain = [NSString stringWithFormat:@"gui/%u", getuid()];
    const char *const argv[] = { "launchctl", "bootout", domain.UTF8String, path.fileSystemRepresentation, NULL };

    run_tool(argv, NULL, 0);   /* fails when it was not loaded: nothing to do */
}

/*
 * trash_path — move one file or folder to the Trash as the current user; a
 * launch agent is unloaded first.
 *
 * Inputs:
 *   path — item to trash; one that is already gone counts as done
 * Output:
 *   YES on success, NO if the move failed (typically: owned by root).
 */
BOOL
trash_path(NSString *path)
{
    NSFileManager *fm = [NSFileManager defaultManager];

    if ([fm attributesOfItemAtPath:path error:nil] == nil) {
        return YES;
    }
    unload_agent(path);
    return [fm trashItemAtURL:[NSURL fileURLWithPath:path] resultingItemURL:nil error:nil];
}

/*
 * trash_as_admin — move protected items to the current user's Trash as root.
 * macOS shows its own "AppCleaner wants to make changes" password prompt once
 * for the whole batch. Each item is moved into ~/.Trash (renamed "name 2" and
 * so on if the name is taken) and handed back to the user so the Trash can be
 * emptied normally. Paths that are not absolute, or are the root of a volume,
 * are refused, and a launch daemon is unloaded first. Runs on the calling
 * thread, which must be the main thread (NSAppleScript).
 *
 * Inputs:
 *   paths — items trash_path() could not move
 * Output:
 *   nil on success, else a message (the user cancelled, or the script failed).
 */
NSString *
trash_as_admin(NSArray<NSString *> *paths)
{
    NSMutableArray<NSString *> *eligible = [NSMutableArray array];
    NSString *trash = [NSHomeDirectory() stringByAppendingPathComponent:@".Trash"];
    NSString *command, *source;
    NSDictionary *error = nil;

    for (NSString *path in paths) {
        if ([path hasPrefix:@"/"] && path.pathComponents.count > 2 && ![path containsString:@"\n"]) {
            [eligible addObject:path];
        }
    }
    if (eligible.count == 0) {
        return @"No item was eligible for an administrator move.";
    }
    command = [NSString stringWithFormat:
        @"t=%@; for p in %@; do b=${p##*/}; d=\"$t/$b\"; n=1; "
         "case \"$p\" in /Library/LaunchDaemons/*.plist) launchctl bootout system \"$p\" 2>/dev/null;; esac; "
         "while [ -e \"$d\" ] || [ -L \"$d\" ]; do n=$((n+1)); d=\"$t/$b $n\"; done; "
         "mv -- \"$p\" \"$d\" && chown -R -h %u:%u \"$d\"; done",
        shared_subprocess_quote(trash), shared_subprocess_arguments(eligible), getuid(), getgid()];
    source = [NSString stringWithFormat:
        @"do shell script \"%@\" with prompt \"AppCleaner needs permission to move protected items to the Trash.\" "
         "with administrator privileges",
        [[command stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"]
            stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""]];
    if ([[[NSAppleScript alloc] initWithSource:source] executeAndReturnError:&error] != nil) {
        return nil;
    }
    return [error[NSAppleScriptErrorNumber] intValue] == -128 ? @"The administrator password prompt was cancelled."
                                                             : (error[NSAppleScriptErrorMessage] ?: @"Unknown error.");
}
