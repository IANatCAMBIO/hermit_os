/*
 * backup.h — archives of Claude Code's configuration: making, restoring and
 * listing them, and clearing out what they leave out.
 *
 * An archive is a .tgz of ~/.claude.json and ~/.claude, named from the home
 * folder, without what Claude Code rebuilds by itself: the format of the
 * claude_code_bkup script, whose archives can be restored here and the other
 * way round.  Everything here blocks: call it off the main thread.
 */
#import <Foundation/Foundation.h>

/* Told now and then what the work is doing; returns NO to stop it. */
typedef BOOL (^backup_report)(NSString *status);

@interface backup_archive : NSObject
@property (nonatomic, copy) NSString *path;
@property (nonatomic, copy) NSString *name;
@property (nonatomic) int64_t modified;            /* seconds since the epoch */
@property (nonatomic) int64_t size;
@property (nonatomic, readonly) NSString *row_id;  /* the path                */
@end

/*
 * backup_list — the archives in a folder.
 *
 * Inputs:
 *   dir — the folder; it need not exist
 *
 * Output: a record for each .tgz, unordered.
 */
NSArray<backup_archive *> *backup_list(NSString *dir);

/*
 * backup_create — write an archive, claude-backup-<time>.tgz, that only its
 * owner can read: it holds sign-ins.
 *
 * Inputs:
 *   dir     — the folder to write it in, created if need be
 *   report  — told how far it is; returning NO stops it
 *   warning — set when some files changed while they were read, which a
 *             running session makes happen and does no harm; nil otherwise
 *   problem — set on failure; nil if it was stopped
 *
 * Output: the archive's path; nil if it failed or was stopped, which leaves
 *         no file.
 */
NSString *backup_create(NSString *dir, backup_report report, NSString **warning, NSString **problem);

/*
 * backup_check — whether an archive is one of these and safe to unpack over
 * the home folder: it can be read to its end, no path in it is absolute or
 * climbs out, and it holds nothing but ~/.claude.json and ~/.claude.
 *
 * Inputs:
 *   archive — the archive
 *   report  — told what is going on; returning NO stops it
 *   problem — set when it is not; nil if it was stopped
 *
 * Output: which of the two it holds, named from the home folder; nil if it
 *         is not sound.
 */
NSArray<NSString *> *backup_check(NSString *archive, backup_report report, NSString **problem);

/*
 * backup_restore — unpack an archive, checked first, over the home folder.
 *
 * Merging, what the archive holds replaces what is there and everything else
 * stays.  Clean, what the archive holds is moved aside first, so that nothing
 * newer remains, and is put back if unpacking fails or is stopped.
 *
 * Inputs:
 *   archive — the archive
 *   clean   — YES for a clean restore
 *   report  — told how far it is; returning NO stops it
 *   problem — set on failure, saying what state things are in; nil if it was
 *             stopped with nothing changed
 *
 * Output: YES on success.
 */
BOOL backup_restore(NSString *archive, BOOL clean, backup_report report, NSString **problem);

/*
 * backup_cruft — what is in the configuration now that a backup leaves out:
 * caches, state and leftovers Claude Code rebuilds or no longer needs.
 *
 * Inputs:
 *   size — receives how many bytes they take on disk
 *
 * Output: their absolute paths, sorted, none inside another.
 */
NSArray<NSString *> *backup_cruft(int64_t *size);

/*
 * backup_remove_cruft — delete such paths, for good.
 *
 * Inputs:
 *   paths — from backup_cruft
 *
 * Output: the paths that could not be deleted.
 */
NSArray<NSString *> *backup_remove_cruft(NSArray<NSString *> *paths);
