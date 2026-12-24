/*
 * terminal.m — Claude Code in Terminal.
 */
#import "terminal.h"

#import <Cocoa/Cocoa.h>

#import "shared_subprocess.h"

static NSString *const terminal_id = @"com.apple.Terminal";

/* Where Claude Code is installed when the shell's own PATH does not say. */
static NSString *const usual_places =
    @"$HOME/.local/bin:$HOME/.claude/local:/opt/homebrew/bin:/opt/local/bin:/usr/local/bin:$HOME/.bun/bin";

/* AppleScript's error when the user has said no to controlling Terminal. */
static const NSInteger not_permitted = -1743;

/*
 * terminal_script — see terminal.h.
 */
NSString *
terminal_script(NSString *folder, NSString *session_id)
{
    NSString *resume = session_id != nil
        ? [@" --resume " stringByAppendingString:shared_subprocess_quote(session_id)] : @"";

    return [NSString stringWithFormat:@"#!/bin/sh\n"
                                       "rm -f \"$0\"\n"
                                       "cd %@ || exit 1\n"
                                       "PATH=\"$PATH:%@\"\n"
                                       "export PATH\n"
                                       "clear\n"
                                       "claude%@\n"
                                       "exec \"${SHELL:-/bin/zsh}\" -l\n",
                                      shared_subprocess_quote(folder), usual_places, resume];
}

/*
 * terminal_open_claude — see terminal.h.  Terminal runs a .command file it is
 * given to open, in a new window and with the user's own environment; unlike
 * AppleScript, that needs no permission.
 */
void
terminal_open_claude(NSString *folder, NSString *session_id, void (^done)(NSString *problem))
{
    NSString *file = [NSTemporaryDirectory() stringByAppendingPathComponent:
        [NSString stringWithFormat:@"shepherd-%@.command", NSUUID.UUID.UUIDString]];
    NSURL *terminal = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:terminal_id];

    if (terminal == nil) {
        done(@"Terminal is not on this Mac.");
        return;
    }
    if (![NSFileManager.defaultManager createFileAtPath:file
                                               contents:[terminal_script(folder, session_id)
                                                            dataUsingEncoding:NSUTF8StringEncoding]
                                             attributes:@{ NSFilePosixPermissions : @0700 }]) {
        done([file stringByAppendingString:@" cannot be written."]);
        return;
    }
    [NSWorkspace.sharedWorkspace openURLs:@[ [NSURL fileURLWithPath:file] ] withApplicationAtURL:terminal
                            configuration:[NSWorkspaceOpenConfiguration configuration]
                        completionHandler:^(NSRunningApplication *app, NSError *error) {
        if (error != nil) {
            [NSFileManager.defaultManager removeItemAtPath:file error:NULL];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            done(error.localizedDescription);
        });
    }];
}

/*
 * terminal_show_tty — see terminal.h.
 */
BOOL
terminal_show_tty(NSString *tty, NSString **problem)
{
    NSString *source = [NSString stringWithFormat:
        @"tell application id \"%@\"\n"
         "  repeat with w in windows\n"
         "    repeat with t in tabs of w\n"
         "      if tty of t is \"%@\" then\n"
         "        set selected of t to true\n"
         "        set miniaturized of w to false\n"
         "        set index of w to 1\n"
         "        activate\n"
         "        return true\n"
         "      end if\n"
         "    end repeat\n"
         "  end repeat\n"
         "end tell\n"
         "return false\n", terminal_id, tty];
    NSDictionary *error = nil;
    BOOL running = [NSRunningApplication runningApplicationsWithBundleIdentifier:terminal_id].count > 0;
    BOOL found = running && [[[NSAppleScript alloc] initWithSource:source] executeAndReturnError:&error].booleanValue;

    if (found) {
        return YES;
    }
    if (error == nil) {
        *problem = @"It is not in a Terminal window. It may be running in another terminal app, in an editor or in "
                    "the background.";
    } else if ([error[NSAppleScriptErrorNumber] integerValue] == not_permitted) {
        *problem = @"Shepherd may not control Terminal. Allow it in System Settings ▸ Privacy & Security ▸ Automation.";
    } else {
        *problem = error[NSAppleScriptErrorMessage] ?: @"Terminal did not answer.";
    }
    return NO;
}
