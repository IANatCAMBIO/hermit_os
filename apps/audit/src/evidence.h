/*
 * evidence.h — what there is to know about a finding besides its value: who
 * a signer is by name, what a startup item runs, whether a file is the one
 * macOS came with.  Found on this Mac alone, without the network.
 */
#import "baseline.h"

/* Who made a program. */
typedef NS_ENUM(NSInteger, signer_kind) {
    signer_unreadable,
    signer_unsigned,
    signer_broken,              /* the program is not what was signed   */
    signer_nobody,              /* signed without a certificate         */
    signer_unknown,             /* with one that Apple did not issue    */
    signer_own,                 /* with the user's                      */
    signer_known,               /* a developer known to Apple, or Apple */
};

/* What a launchd job runs. */
@interface startup_item : NSObject
@property (nonatomic, copy) NSString *program;      /* nil when it names none                  */
@property (nonatomic, assign) BOOL as_root;
@property (nonatomic, assign) BOOL missing;         /* the program is not there                */
@property (nonatomic, assign) BOOL compiled;        /* it is no script; then signer is set     */
@property (nonatomic, assign) signer_kind signer;
@property (nonatomic, copy) NSString *weak_place;   /* where others than root can change what
                                                     * runs as root; nil for nowhere           */
@property (nonatomic, copy) NSString *text;         /* all of it, in sentences                 */
@end

/*
 * evidence_for — look into a finding.  Reads files: not on the main thread.
 *
 * Inputs:
 *   entry   — the finding
 *   settled — set to YES when the evidence leaves nothing to wonder about: an
 *             original file of macOS, a folder only root can change
 *
 * Output: sentences; "" when there is nothing to add.
 */
NSString *evidence_for(finding *entry, BOOL *settled);

/*
 * evidence_signer — who signed a program.  Not on the main thread.
 *
 * Inputs:
 *   path — the program, or its bundle
 *   kind — receives which kind of signer
 *
 * Output: a sentence.
 */
NSString *evidence_signer(NSString *path, signer_kind *kind);

/*
 * evidence_startup — read a launchd job.  Not on the main thread.
 *
 * Inputs:
 *   path — its property list
 *
 * Output: the job, or nil if it cannot be read.
 */
startup_item *evidence_startup(NSString *path);

/*
 * evidence_only_root — whether a record says that only root can change the
 * file.
 *
 * Inputs:
 *   value — the record's value (snapshot.h)
 *
 * Output: YES if so.
 */
BOOL evidence_only_root(NSString *value);
