/*
 * remedy.m — what the button of an issue does about it.
 */
#import "remedy.h"

#import "shared_subprocess.h"

#include <unistd.h>

static const NSTimeInterval launchctl_timeout = 15;

/* Starts a command that takes something away: $k is a new folder for it. */
static NSString *const keep = @"umask 077; k='" REMEDY_KEPT "'/$(date +%Y-%m-%d-%H%M%S)-$$; mkdir -p \"$k\" && ";

@implementation remedy

/*
 * init_with_kind:subject:button:effect: — a remedy.
 *
 * Inputs:
 *   kind, subject, button, effect — the properties
 *
 * Output: the remedy.
 */
- (instancetype)
init_with_kind:(remedy_kind)kind subject:(NSString *)subject button:(NSString *)button effect:(NSString *)effect
{
    self = [super init];
    if (self != nil) {
        _kind = kind;
        _subject = [subject copy];
        _button = [button copy];
        _effect = [effect copy];
    }
    return self;
}

@end

/*
 * remedy_type — see remedy.h.
 */
remedy *
remedy_type(NSString *command, NSString *effect)
{
    return [[remedy alloc] init_with_kind:remedy_steps subject:command button:@"Copy Command" effect:effect];
}

/*
 * remedy_settings — see remedy.h.
 */
remedy *
remedy_settings(NSString *page, NSString *effect)
{
    return [[remedy alloc] init_with_kind:remedy_open subject:[@"x-apple.systempreferences:" stringByAppendingString:page]
                                   button:@"Open System Settings" effect:effect];
}

/*
 * remedy_run — see remedy.h.
 */
remedy *
remedy_run(NSString *button, NSString *command, NSString *effect)
{
    return [[remedy alloc] init_with_kind:remedy_admin subject:command button:button effect:effect];
}

/*
 * remedy_discard — see remedy.h.
 */
remedy *
remedy_discard(NSString *path, NSString *effect)
{
    return [[remedy alloc] init_with_kind:remedy_trash subject:path button:@"Move to Trash"
                                   effect:[effect stringByAppendingString:@" To undo it, put it back from the Trash."]];
}

/*
 * remedy_set_aside — see remedy.h.
 */
remedy *
remedy_set_aside(NSString *path, NSString *effect)
{
    NSString *file = shared_subprocess_quote(path), *stop = @"";
    NSString *folder = shared_subprocess_quote(path.stringByDeletingLastPathComponent);

    if ([path hasPrefix:NSHomeDirectory()]) {
        return remedy_discard(path, effect);
    }
    if ([path hasPrefix:@"/Library/LaunchDaemons/"]) {
        stop = [NSString stringWithFormat:@"launchctl bootout system %@ 2>/dev/null; ", file];
    } else if ([path hasPrefix:@"/Library/LaunchAgents/"]) {
        stop = [NSString stringWithFormat:@"launchctl bootout gui/%u %@ 2>/dev/null; ", getuid(), file];
    }
    return remedy_run(@"Set Aside", [NSString stringWithFormat:@"%@%@mkdir -p \"$k\"%@ && mv -- %@ \"$k\"%@/",
                                                               stop, keep, folder, file, folder],
                      [effect stringByAppendingString:@" To undo it, move it back from “" REMEDY_KEPT
                                                       "”, which only root can open."]);
}

/*
 * remedy_drop_cron — see remedy.h.
 */
remedy *
remedy_drop_cron(NSString *user)
{
    NSString *name = shared_subprocess_quote(user);

    return remedy_run(@"Remove These Jobs",
                      [NSString stringWithFormat:@"%@crontab -u %@ -l > \"$k\"/crontab && crontab -u %@ -r", keep, name, name],
                      [NSString stringWithFormat:@"All scheduled jobs of “%@” are removed, and no longer run. A copy is "
                                                  "kept in “" REMEDY_KEPT "”. To undo it: sudo crontab -u %@ <the copy>.",
                                                 user, user]);
}

/*
 * remedy_drop_host — see remedy.h.
 */
remedy *
remedy_drop_host(NSString *line)
{
    /* Written into the file there is, which keeps its owner and permissions. */
    NSString *command = [NSString stringWithFormat:
        @"%@cp /private/etc/hosts \"$k\"/hosts && grep -vxF -e %@ \"$k\"/hosts > \"$k\"/new && "
         "cat \"$k\"/new > /private/etc/hosts && rm \"$k\"/new && dscacheutil -flushcache && killall -HUP mDNSResponder",
        keep, shared_subprocess_quote(line)];

    return remedy_run(@"Remove This Line", command,
                      [NSString stringWithFormat:@"The line “%@” is taken out of /etc/hosts, and the names in it are looked "
                                                  "up on the network again. The old file is kept in “" REMEDY_KEPT "”.",
                                                 [line stringByReplacingOccurrencesOfString:@"\t" withString:@" "]]);
}

/*
 * remedy_restore — see remedy.h.
 */
remedy *
remedy_restore(NSString *path, NSString *original, NSString *check, NSString *mode)
{
    NSString *file = shared_subprocess_quote(path), *source = shared_subprocess_quote(original);

    return remedy_run(@"Restore Apple’s Original",
                      [NSString stringWithFormat:@"%@ && { %@cp %@ \"$k\"/ && install -o root -g wheel -m %@ %@ %@; }",
                                                 check, keep, file, mode, source, file],
                      [NSString stringWithFormat:@"%@ becomes the file that this version of macOS comes with. What was added "
                                                  "to it stops working. The file as it is now is kept in “" REMEDY_KEPT "”.",
                                                 path]);
}

/*
 * remedy_stop_service — see remedy.h.
 */
remedy *
remedy_stop_service(NSString *label, NSString *effect)
{
    NSString *name = shared_subprocess_quote([@"system/" stringByAppendingString:label]);

    return remedy_run(@"Turn Off", [NSString stringWithFormat:@"launchctl disable %@ && "
                                                               "{ launchctl bootout %@ 2>/dev/null; true; }", name, name],
                      effect);
}

/*
 * remedy_own_file — see remedy.h.
 */
NSString *
remedy_own_file(NSString *path)
{
    NSError *error = nil;

    if ([path.stringByDeletingLastPathComponent hasSuffix:@"/Library/LaunchAgents"]) {
        /* It need not be running. */
        shared_subprocess_run(@"/bin/launchctl", @[ @"bootout", [NSString stringWithFormat:@"gui/%u", getuid()], path ],
                              nil, launchctl_timeout, nil, NULL, NULL, NULL);
    }
    return [NSFileManager.defaultManager trashItemAtURL:[NSURL fileURLWithPath:path] resultingItemURL:nil error:&error]
        ? nil : error.localizedDescription;
}
