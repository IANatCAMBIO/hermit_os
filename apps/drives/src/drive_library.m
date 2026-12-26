/*
 * drive_library.m — the drives there are, and how each is mounted.
 */
#import "drive_library.h"

#import "mount_ident.h"
#import "mount_links.h"

#include "look.h"

static NSString *const my_drive_name = @"My Drive";

@implementation drive_record

/*
 * state_order — see drive_library.h.
 */
- (NSInteger)
state_order
{
    return self.mount != nil ? self.state : mount_state_ok + 1;
}

/*
 * state_text — see drive_library.h.
 */
- (NSString *)
state_text
{
    static NSString *const texts[] = {
        [mount_state_not_allowed] = @"● Not allowed",
        [mount_state_stuck]       = @"● Not answering",
        [mount_state_errors]      = @"● Errors",
        [mount_state_checking]    = @"● Checking",
        [mount_state_ok]          = @"● Mounted",
    };

    return self.mount != nil ? texts[self.state] : @"Not mounted";
}

/*
 * access_text — see drive_library.h.
 */
- (NSString *)
access_text
{
    if (self.mount == nil) {
        return @"";
    }
    return self.writable ? @"Read and write" : @"Read only";
}

@end

@implementation drive_library {
    mounts *_mounts;
    google_session *_session;
    drive_client *_client;
    mount_health *_health;
    NSTimer *_poll;
    NSArray<drive_file *> *_shared_drives;      /* as Google last listed them */
    NSArray<mount_record *> *_mounted;
    NSDictionary<NSString *, NSString *> *_links;       /* by mount */
    NSUInteger _reading;                        /* counts the refreshes; an old one's answers are dropped */
}

/*
 * init_with_mounts:session:client: — see drive_library.h.
 */
- (instancetype)
init_with_mounts:(mounts *)mounted session:(google_session *)session client:(drive_client *)client
{
    __weak drive_library *weak_self;

    self = [super init];
    if (self == nil) {
        return nil;
    }
    weak_self = self;
    _mounts = mounted;
    _session = session;
    _client = client;
    _drives = @[];
    _shared_drives = @[];
    _mounted = @[];
    _links = @{};
    _health = [[mount_health alloc] init];
    _health.changed = ^{
        [weak_self rebuild];
    };
    _health.stuck = ^(mount_record *mount) {
        drive_library *library = weak_self;

        if (library.stuck != nil) {
            library.stuck(mount);
        }
    };
    _poll = [NSTimer scheduledTimerWithTimeInterval:look_poll_s repeats:YES block:^(NSTimer *timer) {
        [weak_self poll];
    }];
    _poll.tolerance = look_poll_s / 10;
    return self;
}

/*
 * dealloc — stop the clock.
 */
- (void)
dealloc
{
    [_poll invalidate];
}

/*
 * poll — have the mounts ask Google for changes, if any can.
 */
- (void)
poll
{
    if (self.signed_in && _mounted.count > 0) {
        [_mounts poll];
    }
}

/* ── Reading ────────────────────────────────────────────────────────────── */

/*
 * refresh — see drive_library.h.  The keychain and the links are read off the
 * main thread, then the mounts, then Google's list, each shown as it comes.
 */
- (void)
refresh
{
    google_session *session = _session;
    NSUInteger reading = ++_reading;

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL signed_in = session.signed_in, has_client = session.has_client;

        dispatch_async(dispatch_get_main_queue(), ^{
            if (reading != self->_reading) {
                return;
            }
            self->_signed_in = signed_in;
            self->_has_client = has_client;
            [self read_mounts:reading];
        });
    });
}

/*
 * read_mounts: — read the mounts, then Google's list.
 *
 * Inputs:
 *   reading — the refresh this is of
 */
- (void)
read_mounts:(NSUInteger)reading
{
    [_mounts list:^(NSArray<mount_record *> *mounted, NSError *error) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSMutableDictionary<NSString *, NSString *> *links = [NSMutableDictionary dictionary];

            for (mount_record *mount in mounted) {
                links[mount.ident] = mount_link(mount.ident);
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                if (reading != self->_reading) {
                    return;
                }
                if (mounted != nil) {
                    self->_mounted = mounted;
                    self->_links = links;
                }
                [self->_health watch:self->_signed_in ? self->_mounted : @[]];
                [self rebuild];
                [self read_drives:reading];
            });
        });
    }];
}

/*
 * read_drives: — have Google list the shared drives.
 *
 * Inputs:
 *   reading — the refresh this is of
 */
- (void)
read_drives:(NSUInteger)reading
{
    if (!_signed_in) {
        _shared_drives = @[];
        _problem = nil;
        [self rebuild];
        return;
    }
    [_client shared_drives:^(NSArray<drive_file *> *drives, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (reading != self->_reading) {
                return;
            }
            self->_shared_drives = drives ?: self->_shared_drives;
            self->_problem = error;
            [self rebuild];
        });
    }];
}

/*
 * record_for:shared_drive:mount: — a drive's row.
 *
 * Inputs:
 *   name         — its name
 *   shared_drive — its id, or nil for My Drive
 *   mount        — how it is mounted, or nil
 *
 * Output: the row.
 */
- (drive_record *)
record_for:(NSString *)name shared_drive:(NSString *)shared_drive mount:(mount_record *)mount
{
    drive_record *drive = [[drive_record alloc] init];

    drive.row_id = shared_drive ?: my_drive_folder;
    drive.name = name;
    drive.shared_drive = shared_drive;
    drive.mount = mount;
    if (mount != nil) {
        drive.writable = mount_ident_writable(mount.ident);
        drive.state = [_health state_of:mount];
        drive.link = _links[mount.ident];
    }
    return drive;
}

/*
 * rebuild — make the rows from what is known: a row for each mount, and for
 * each drive that has none.  A mounted drive is shown even if Google does
 * not list it, as when signed out.
 */
- (void)
rebuild
{
    NSMutableArray<drive_record *> *mine = [NSMutableArray array], *others = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];

    for (mount_record *mount in _mounted) {
        NSString *shared_drive = mount_ident_shared_drive(mount.ident);

        [seen addObject:shared_drive ?: my_drive_folder];
        [shared_drive == nil ? mine : others addObject:[self record_for:mount.name shared_drive:shared_drive
                                                                  mount:mount]];
    }
    if (_signed_in && mine.count == 0) {
        [mine addObject:[self record_for:my_drive_name shared_drive:nil mount:nil]];
    }
    for (drive_file *drive in _shared_drives) {
        if (![seen containsObject:drive.ident]) {
            [others addObject:[self record_for:drive.name shared_drive:drive.ident mount:nil]];
        }
    }
    [others sortUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"name" ascending:YES
                                                                   selector:@selector(localizedStandardCompare:)] ]];
    _drives = [mine arrayByAddingObjectsFromArray:others];
    if (self.changed != nil) {
        self.changed();
    }
}

/* ── Doing ──────────────────────────────────────────────────────────────── */

/*
 * signed_in_again — see drive_library.h.
 */
- (void)
signed_in_again
{
    [_mounts signed_in];
    [self refresh];
}

/*
 * mount:writable:done: — see drive_library.h.
 */
- (void)
mount:(drive_record *)drive writable:(BOOL)writable done:(void (^)(NSError *error))done
{
    [_mounts mount:mount_ident_make(drive.shared_drive, writable) name:drive.name done:^(NSError *error) {
        [self refresh];
        done(error);
    }];
}

/*
 * unmount:done: — see drive_library.h.
 */
- (void)
unmount:(mount_record *)mount done:(void (^)(NSString *kept, NSError *error))done
{
    [_mounts unmount:mount done:^(NSString *kept, NSError *error) {
        NSError *problem = error;

        if (problem == nil) {
            mount_link_remove(mount.ident, &problem);
        }
        [self refresh];
        done(kept, problem);
    }];
}

/*
 * remount:done: — see drive_library.h.
 */
- (void)
remount:(mount_record *)mount done:(void (^)(NSString *kept, NSError *error))done
{
    [_mounts unmount:mount done:^(NSString *kept, NSError *error) {
        if (error != nil) {
            [self refresh];
            done(kept, error);
            return;
        }
        [self->_health forget:mount.ident];
        [self->_mounts mount:mount.ident name:mount.name done:^(NSError *problem) {
            [self refresh];
            done(kept, problem);
        }];
    }];
}

@end
