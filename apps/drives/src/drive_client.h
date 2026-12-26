/*
 * drive_client.h — the Google Drive API (version 3), as far as mounting a
 * drive needs it.  Every call asks the session for a token by itself, and
 * answers on some background thread.
 */
#import <Foundation/Foundation.h>

#import "drive_file.h"
#import "google_session.h"

/* Google's refusals: the code is the HTTP status, and drive_error_reason in
 * the user info is Google's word for it ("storageQuotaExceeded"), if any. */
extern NSErrorDomain const drive_error_domain;
extern NSErrorUserInfoKey const drive_error_reason;

typedef void (^drive_file_handler)(drive_file *file, NSError *error);
typedef void (^drive_files_handler)(NSArray<drive_file *> *files, NSError *error);

@interface drive_client : NSObject

/* The program's client. */
@property (class, nonatomic, readonly) drive_client *shared;

/*
 * init_with_configuration:session: — a client.
 *
 * Inputs:
 *   configuration — for its connections
 *   session       — gives it the tokens
 *
 * Output: the client.
 */
- (instancetype)init_with_configuration:(NSURLSessionConfiguration *)configuration
                                session:(google_session *)session;

/* ── Looking ────────────────────────────────────────────────────────────── */

/*
 * shared_drives: — every shared drive the user can open, as folders.
 *
 * Inputs:
 *   done — called with them, or an error
 */
- (void)shared_drives:(drive_files_handler)done;

/*
 * list_folder:shared_drive:each:done: — what a folder holds, trashed files
 * left out.
 *
 * Inputs:
 *   folder       — the folder's id
 *   shared_drive — the shared drive it is in, or nil
 *   each         — called with each page of up to 1000 as it comes; may be nil
 *   done         — called once with all of them, or an error
 */
- (void)list_folder:(NSString *)folder shared_drive:(NSString *)shared_drive
               each:(void (^)(NSArray<drive_file *> *page))each done:(drive_files_handler)done;

/*
 * find_tagged:value:folder:shared_drive:done: — a file by its tag.
 *
 * Inputs:
 *   tag, value   — the tag; neither has a quote or a backslash in it
 *   folder       — the id of the folder it is in
 *   shared_drive — the shared drive that is in, or nil
 *   done         — called with the file, with nothing if there is none, or
 *                  with an error
 */
- (void)find_tagged:(NSString *)tag value:(NSString *)value folder:(NSString *)folder
       shared_drive:(NSString *)shared_drive done:(drive_file_handler)done;

/*
 * get_file:done: — one file.
 *
 * Inputs:
 *   ident — its id
 *   done  — called with it, or an error
 */
- (void)get_file:(NSString *)ident done:(drive_file_handler)done;

/*
 * download:progress:done: — a file's bytes.
 *
 * Inputs:
 *   ident    — its id
 *   progress — given the download as its one unit; cancelling it cancels that
 *   done     — called with a temporary file the caller owns, or an error
 */
- (void)download:(NSString *)ident progress:(NSProgress *)progress done:(void (^)(NSURL *file, NSError *error))done;

/*
 * fetch_thumbnail:done: — a small picture of a file.
 *
 * Inputs:
 *   address — the file's `thumbnail`
 *   done    — called with the picture, or nil if there is none to be had
 */
- (void)fetch_thumbnail:(NSString *)address done:(void (^)(NSData *picture))done;

/* ── Changing ───────────────────────────────────────────────────────────── */

/*
 * create_folder:parent:tags:done: — a new folder.
 *
 * Inputs:
 *   name   — its name
 *   parent — the id of the folder it goes in
 *   tags   — its tags
 *   done   — called with it, or an error
 */
- (void)create_folder:(NSString *)name parent:(NSString *)parent tags:(NSDictionary<NSString *, NSString *> *)tags
                 done:(drive_file_handler)done;

/*
 * upload:name:parent:tags:done: — a new file.  It is sent from disk, never held
 * in memory.
 *
 * Inputs:
 *   contents — the file with its bytes
 *   name     — its name
 *   parent   — the id of the folder it goes in
 *   tags     — its tags
 *   done     — called with it, or an error
 */
- (void)upload:(NSURL *)contents name:(NSString *)name parent:(NSString *)parent
          tags:(NSDictionary<NSString *, NSString *> *)tags done:(drive_file_handler)done;

/*
 * replace:contents:done: — a file's bytes, for new ones, sent from disk.
 *
 * Inputs:
 *   ident    — the file's id
 *   contents — the file with the new bytes
 *   done     — called with the file as it is then, or an error
 */
- (void)replace:(NSString *)ident contents:(NSURL *)contents done:(drive_file_handler)done;

/*
 * change:values:add_parent:remove_parents:done: — a file's name, place or
 * whether it is in the trash.
 *
 * Inputs:
 *   ident   — the file's id
 *   values  — the new values, as the API names them; may be empty
 *   parent  — the id of the folder to move it to, or nil
 *   parents — the ids of those to take it out of, or nil
 *   done    — called with the file as it is then, or an error
 */
- (void)change:(NSString *)ident values:(NSDictionary *)values add_parent:(NSString *)parent
    remove_parents:(NSArray<NSString *> *)parents done:(drive_file_handler)done;

/* ── Following changes ──────────────────────────────────────────────────── */

/*
 * change_mark:done: — a mark for this moment, to ask for later changes with.
 *
 * Inputs:
 *   shared_drive — the shared drive to follow, or nil for My Drive
 *   done         — called with the mark, or an error
 */
- (void)change_mark:(NSString *)shared_drive done:(void (^)(NSString *mark, NSError *error))done;

/*
 * changes_since:shared_drive:done: — what changed after a mark.
 *
 * Inputs:
 *   mark         — the mark
 *   shared_drive — as for change_mark:
 *   done         — called with the files changed or added, the ids of those
 *                  deleted or trashed, and the mark for the next call; or an
 *                  error, whose code is 400 for a mark Google no longer takes
 */
- (void)changes_since:(NSString *)mark shared_drive:(NSString *)shared_drive
                 done:(void (^)(NSArray<drive_file *> *changed, NSArray<NSString *> *gone, NSString *next,
                                NSError *error))done;

@end
