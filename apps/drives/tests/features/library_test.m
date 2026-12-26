/*
 * library_test.m — the drives listed, mounted, linked and unmounted, with
 * stand-ins for Google Drive and for macOS's mounts.
 */
#import "drive_library.h"
#import "mount_links.h"

#include "check.h"
#include "fakes.h"

static const double limit = 5.0;

/*
 * names — the drives' names, in order.
 */
static NSString *
names(drive_library *library)
{
    return [[library.drives valueForKey:@"name"] componentsJoinedByString:@", "];
}

/*
 * test_links — that a link replaces only a link.
 *
 * Inputs:
 *   folder — a mount's folder
 */
static void
test_links(NSString *folder)
{
    NSFileManager *files = NSFileManager.defaultManager;
    NSString *home = NSHomeDirectory(), *precious = [home stringByAppendingPathComponent:@"precious"];
    NSString *one = [home stringByAppendingPathComponent:@"one"], *two = [home stringByAppendingPathComponent:@"two"];
    NSError *error = nil;

    [files createDirectoryAtPath:[precious stringByAppendingPathComponent:@"work"] withIntermediateDirectories:YES
                      attributes:nil error:NULL];
    check(!mount_link_set(@"ro_root", precious, folder, &error) && error != nil &&
          [files fileExistsAtPath:[precious stringByAppendingPathComponent:@"work"]],
          "link: a real folder is not replaced");
    check(mount_link_set(@"ro_root", one, folder, NULL) &&
          [[files destinationOfSymbolicLinkAtPath:one error:NULL] isEqualToString:folder], "link: made");
    check(mount_link_set(@"ro_root", two, folder, NULL) &&
          [files attributesOfItemAtPath:one error:NULL] == nil, "link: moved");
    check_str(mount_link(@"ro_root"), two, @"link: written down");
    [files removeItemAtPath:two error:NULL];
    [files createDirectoryAtPath:two withIntermediateDirectories:YES attributes:nil error:NULL];
    check(!mount_link_remove(@"ro_root", NULL) && [files fileExistsAtPath:two],
          "link: a folder put in its place is not removed");
    [files removeItemAtPath:two error:NULL];
    check(mount_link_remove(@"ro_root", NULL) && mount_link(@"ro_root") == nil, "link: forgotten");
}

/*
 * main — run them.
 */
int
main(void)
{
    @autoreleasepool {
        fake_session *session = [[fake_session alloc] init];
        fake_mounts *mounted = [[fake_mounts alloc] init];
        drive_library *library = [[drive_library alloc] init_with_mounts:mounted session:session
                                                                  client:fake_google_client(session)];
        NSString *link = [NSHomeDirectory() stringByAppendingPathComponent:@"work"];
        __block BOOL done = NO;

        check_sandbox();
        for (NSString *name in @[ @"Zoo", @"Work", @"Archive 10", @"Archive 9", @"Garden" ]) {
            fake_file([@"d-" stringByAppendingString:name], name, @"drive", nil, nil);
        }
        [library refresh];
        check_spin(0.5);
        check(library.drives.count == 0 && !library.signed_in, "library: nothing while signed out");
        session.signed_in = session.has_client = YES;
        [library refresh];
        check_wait(^bool { return library.drives.count == 6; }, limit);
        check_str(names(library), @"My Drive, Archive 9, Archive 10, Garden, Work, Zoo",
                  @"library: every page of the drives, in order");

        [library mount:library.drives[4] writable:NO done:^(NSError *error) {
            done = error == nil;
        }];
        check_wait(^bool { return done && library.drives[4].mount != nil && library.drives[4].state ==
                                                                                 mount_state_ok; }, limit);
        check(library.drives[4].mount != nil && !library.drives[4].writable && library.drives.count == 6,
              "mount: the drive's own row says so");
        check(library.drives[4].state == mount_state_ok, "mount: and that it answers");
        test_links(library.drives[4].mount.folder);

        mount_link_set(library.drives[4].mount.ident, link, library.drives[4].mount.folder, NULL);
        session.signed_in = NO;
        [library refresh];
        check_wait(^bool { return library.drives.count == 1; }, limit);
        check_str(names(library), @"Work", @"signed out: a mounted drive is still shown");
        check_str(library.drives[0].link, link, @"signed out: with its link");

        mounted.kept = @"/kept";
        done = NO;
        [library remount:library.drives[0].mount done:^(NSString *kept, NSError *error) {
            done = [kept isEqualToString:@"/kept"] && error == nil;
        }];
        check(done && mount_link(mounted.mounted[0].ident) != nil, "remount: says what was kept, and keeps the link");
        done = NO;
        [library unmount:mounted.mounted[0] done:^(NSString *kept, NSError *error) {
            done = error == nil;
        }];
        check_wait(^bool { return library.drives.count == 0; }, limit);
        check(done && library.drives.count == 0 &&
              [NSFileManager.defaultManager attributesOfItemAtPath:link error:NULL] == nil,
              "unmount: the link goes too");
    }
    return check_result();
}
