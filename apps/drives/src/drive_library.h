/*
 * drive_library.h — the drives there are: My Drive, the shared drives, and
 * how each is mounted.  Everything the window shows comes from here, and
 * everything it does goes through here.  Main thread only.
 */
#import "drive_client.h"
#import "google_session.h"
#import "mount_health.h"
#import "mounts.h"

/* A drive, a row of the window's list. */
@interface drive_record : NSObject
@property (nonatomic, copy) NSString *row_id;           /* the shared drive's id, or "root" for My
                                                           Drive; the same mounted or not            */
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *shared_drive;     /* its id; nil for My Drive                  */
@property (nonatomic, strong) mount_record *mount;      /* nil while it is not mounted               */
@property (nonatomic) BOOL writable;                    /* how it is mounted                         */
@property (nonatomic) mount_state state;                /* how the mount is                          */
@property (nonatomic, copy) NSString *link;             /* its symbolic link's path, or nil          */

/* What the list shows and sorts by. */
@property (nonatomic, readonly) NSInteger state_order;  /* those that need the user first            */
@property (nonatomic, readonly) NSString *state_text;   /* "● Mounted"                               */
@property (nonatomic, readonly) NSString *access_text;  /* "Read only"; "" while it is not mounted   */
@end

@interface drive_library : NSObject

/* Every drive: My Drive, then the others by name. */
@property (nonatomic, readonly, copy) NSArray<drive_record *> *drives;

@property (nonatomic, readonly) BOOL signed_in;

/* Whether there is a Google client to sign in with. */
@property (nonatomic, readonly) BOOL has_client;

/* Why Google's list of drives could not be had; nil if it could. */
@property (nonatomic, readonly) NSError *problem;

/* Called whenever any of the above has changed. */
@property (nonatomic, copy) void (^changed)(void);

/* Called when a mount has stopped answering. */
@property (nonatomic, copy) void (^stuck)(mount_record *mount);

/*
 * init_with_mounts:session:client: — the library, empty until refresh.
 *
 * Inputs:
 *   mounted — where the mounts are
 *   session — the sign-in
 *   client  — Google Drive
 *
 * Output: the library.
 */
- (instancetype)init_with_mounts:(mounts *)mounted session:(google_session *)session client:(drive_client *)client;

/*
 * refresh — read it all again.
 */
- (void)refresh;

/*
 * signed_in_again — the user has just signed in: read it all again, and let
 * the mounts go on.
 */
- (void)signed_in_again;

/*
 * mount:writable:done: — mount a drive.
 *
 * Inputs:
 *   drive    — a drive that is not mounted
 *   writable — whether its files can be changed
 *   done     — called with an error if it failed
 */
- (void)mount:(drive_record *)drive writable:(BOOL)writable done:(void (^)(NSError *error))done;

/*
 * unmount:done: — unmount a drive and take its link away.
 *
 * Inputs:
 *   mount — the mount
 *   done  — called with the folder of any changes Google Drive had not got
 *           yet, and an error if it failed
 */
- (void)unmount:(mount_record *)mount done:(void (^)(NSString *kept, NSError *error))done;

/*
 * remount:done: — unmount and mount again, which clears a mount that is
 * stuck.  Its link stays.
 *
 * Inputs:
 *   mount — the mount
 *   done  — as for unmount:done:
 */
- (void)remount:(mount_record *)mount done:(void (^)(NSString *kept, NSError *error))done;

@end
