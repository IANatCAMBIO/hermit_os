/*
 * mounts.h — the mounted drives, which macOS keeps (File Provider domains):
 * they outlive the app and a restart of the Mac.  Main thread only; what is
 * handed over is too.
 */
#import <Foundation/Foundation.h>

/* One mounted drive. */
@interface mount_record : NSObject
@property (nonatomic, copy) NSString *ident;        /* mount_ident.h                                   */
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *folder;       /* where it is on the Mac; nil if macOS did not say */

/* Whether the user lets macOS use it.  A new app's mounts are off until they
 * are switched on in System Settings, and nothing in them can be opened. */
@property (nonatomic) BOOL allowed;
@end

@interface mounts : NSObject

/*
 * list: — the mounted drives.
 *
 * Inputs:
 *   done — called with them, or an error
 */
- (void)list:(void (^)(NSArray<mount_record *> *mounted, NSError *error))done;

/*
 * mount:name:done: — mount a drive.
 *
 * Inputs:
 *   ident — its identifier
 *   name  — the name its folder gets
 *   done  — called with an error if it failed
 */
- (void)mount:(NSString *)ident name:(NSString *)name done:(void (^)(NSError *error))done;

/*
 * unmount:done: — unmount a drive.  Google Drive keeps its files; changes that
 * had not been sent there yet are kept on the Mac.
 *
 * Inputs:
 *   mount — the drive
 *   done  — called with the folder those changes are in, if there were any,
 *           and an error if it failed
 */
- (void)unmount:(mount_record *)mount done:(void (^)(NSString *kept, NSError *error))done;

/*
 * poll — have each mount ask Google what has changed.
 */
- (void)poll;

/*
 * signed_in — the user has signed in again: have macOS try what it had put
 * off for that.
 */
- (void)signed_in;

@end
