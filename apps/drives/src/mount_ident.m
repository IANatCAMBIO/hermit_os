/*
 * mount_ident.m — the name macOS knows a mount by.
 */
#import "mount_ident.h"

NSString *const my_drive_folder = @"root";

static NSString *const read_only = @"ro_", *const read_write = @"rw_";
static NSString *const shared_prefix = @"sharedDrive_";

/*
 * mount_ident_make — see mount_ident.h.
 */
NSString *
mount_ident_make(NSString *shared_drive, BOOL writable)
{
    NSString *what = shared_drive != nil ? [shared_prefix stringByAppendingString:shared_drive] : my_drive_folder;

    return [writable ? read_write : read_only stringByAppendingString:what];
}

/*
 * mount_ident_writable — see mount_ident.h.
 */
BOOL
mount_ident_writable(NSString *ident)
{
    return [ident hasPrefix:read_write];
}

/*
 * mount_ident_shared_drive — see mount_ident.h.
 */
NSString *
mount_ident_shared_drive(NSString *ident)
{
    NSRange prefix = [ident rangeOfString:shared_prefix];

    return prefix.location == NSNotFound ? nil : [ident substringFromIndex:NSMaxRange(prefix)];
}
