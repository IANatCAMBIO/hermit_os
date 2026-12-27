/*
 * program_files.m — see program_files.h.
 */
#import "program_files.h"

#include "look.h"

/*
 * program_app — see program_files.h.
 */
NSString *
program_app(NSString *path)
{
    NSRange app = [path rangeOfString:@".app/"];

    return app.location == NSNotFound ? path : [path substringToIndex:NSMaxRange(app) - 1];
}

/*
 * program_name — see program_files.h.
 */
NSString *
program_name(NSString *path)
{
    NSCharacterSet *not_version = [NSCharacterSet characterSetWithCharactersInString:@"0123456789."].invertedSet;
    NSString *name = path.lastPathComponent;

    while (name.length > 1 && ([name rangeOfCharacterFromSet:not_version].location == NSNotFound ||
                               [name isEqualToString:@"versions"])) {
        path = path.stringByDeletingLastPathComponent;
        name = path.lastPathComponent;
    }
    return [name.pathExtension isEqualToString:@"app"] ? name.stringByDeletingPathExtension : name;
}

/*
 * program_icon — see program_files.h.
 */
NSImage *
program_icon(NSString *path)
{
    NSImage *icon = [[NSWorkspace.sharedWorkspace iconForFile:path] copy];

    icon.size = NSMakeSize(look_row_icon, look_row_icon);
    return icon;
}
