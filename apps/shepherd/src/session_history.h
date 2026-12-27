/*
 * session_history.h — every session kept on this Mac, from the transcripts in
 * ~/.claude/projects.
 */
#import <Foundation/Foundation.h>

@interface session_record : NSObject
@property (nonatomic, copy) NSString *session_id;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *folder;       /* where it was started; "" if not known   */
@property (nonatomic, copy) NSString *transcript;
@property (nonatomic) int64_t modified;             /* seconds since the epoch                 */
@property (nonatomic) int64_t size;                 /* the transcript's                        */
@property (nonatomic) int64_t active;               /* work_time's, of it and its subagents;   */
@property (nonatomic) int64_t first;                /* ... 0 if it has no times                */
@property (nonatomic) int64_t last;
@property (nonatomic, readonly) int64_t span;       /* seconds from first to last              */
@property (nonatomic, readonly) NSString *row_id;   /* the session's id                        */
@end

/*
 * session_history_read — the sessions.  One thread at a time: records follow
 * their transcripts on from the earlier read.
 *
 * Inputs:
 *   known — the records of an earlier read; those whose transcript has not
 *           changed are used again.  May be nil
 *
 * Output: a record for each session, unordered.
 */
NSArray<session_record *> *session_history_read(NSArray<session_record *> *known);

/*
 * session_trash — move a session to the Trash: its transcript, and the folder
 * beside it that holds its subagents' and its large tool results.
 *
 * Inputs:
 *   record — the session
 *   error  — set on failure; may be NULL
 *
 * Output: YES on success.
 */
BOOL session_trash(session_record *record, NSError **error);

/*
 * session_adopt — give a session whose folder has moved or gone another one,
 * by copying its transcript among that folder's: Claude Code finds a session
 * by the folder it is resumed in.  The original stays.
 *
 * Inputs:
 *   record — the session
 *   folder — the folder to resume it in
 *   error  — set on failure; may be NULL
 *
 * Output: YES on success, or if the folder already has the session.
 */
BOOL session_adopt(session_record *record, NSString *folder, NSError **error);
