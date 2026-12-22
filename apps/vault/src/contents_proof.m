/*
 * contents_proof — see contents_proof.h.
 */

#import "contents_proof.h"
#import "NSData+CommonCrypto.h"
#import "vault_proof.h"

/* What opening a file showed about its contents. */
typedef NS_ENUM(NSInteger, proof_finding) {
    proof_finding_none = 0,          /* nothing: the key may be another's,
                                        or the format proves nothing        */
    proof_finding_sound,
    proof_finding_damaged
};

/*
 * proof_group — the work under way, for contents_proof_finish.
 *
 * Output: the group.
 */
static dispatch_group_t
proof_group(void)
{
    static dispatch_group_t group;
    static dispatch_once_t  once;
    dispatch_once(&once, ^{
        group = dispatch_group_create();
    });
    return group;
}

/*
 * proof_queue — where the work is done, one file at a time.
 *
 * Output: the queue.
 */
static dispatch_queue_t
proof_queue(void)
{
    static dispatch_queue_t queue;
    static dispatch_once_t  once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("io.camb.hermit.vault.contents-proof",
                                      dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,
                                                                              QOS_CLASS_USER_INITIATED, 0));
    });
    return queue;
}

/*
 * finding_of — what an attempt to open a file showed.
 *
 * Inputs:
 *   data  — the file's content
 *   error — why it did not open, or nil when it did
 *
 * Output: the finding.
 */
static proof_finding
finding_of(NSData *data, NSError *error)
{
    KPKFileVersion version = [KPKFormat.sharedFormat fileVersionForData:data];
    if (version.format != KPKDatabaseFormatKdbx || version.version < kKPKKdbxFileVersion4) {
        return proof_finding_none;
    }
    if (error == nil) {
        return proof_finding_sound;
    }
    return error.code == KPKErrorKdbxCorruptedEncryptionStream ? proof_finding_damaged : proof_finding_none;
}

/*
 * record — write a finding down; a failure to is logged, no more: the
 * manager then says the file has not been verified.
 *
 * Inputs:
 *   finding — the finding; none writes nothing
 *   data    — the content it is about
 *   url     — the file
 */
static void
record(proof_finding finding, NSData *data, NSURL *url)
{
    if (finding == proof_finding_none) {
        return;
    }
    vault_proof proof = { .when = (int64_t)time(NULL), .sound = finding == proof_finding_sound };
    vault_proof_fingerprint(data.bytes, data.length, proof.sha256);
    if (vault_proof_add(&proof, url.fileSystemRepresentation) != 0) {
        NSLog(@"contents_proof: the finding could not be recorded");
    }
}

/*
 * open_error — try to open a file's content.
 *
 * Inputs:
 *   data — the content
 *   key  — the key
 *
 * Output: nil when it opens, else why not. KeePassKit throws on content
 * cut short in some places; that is an error here like any other.
 */
static NSError *
open_error(NSData *data, KPKCompositeKey *key)
{
    NSError *error = nil;
    @try {
        if ([[KPKTree alloc] initWithData:data key:key error:&error] != nil) {
            return nil;
        }
    } @catch (NSException *exception) {
        error = nil;
    }
    return error ?: [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadCorruptFileError userInfo:nil];
}

/*
 * is_key_error — whether a file may have failed to open only because its
 * key is another: the errors KeePassKit gives for a wrong password.
 *
 * Inputs:
 *   error — why it did not open
 *
 * Output: YES when that may be all.
 */
static BOOL
is_key_error(NSError *error)
{
    return error.code == KPKErrorKdbxHeaderHashVerificationFailed
        || error.code == KPKErrorPasswordAndOrKeyfileWrong;
}

void
contents_proof_unlocked(NSData *data, NSURL *url, NSError *error)
{
    if (data == nil || !url.isFileURL) {
        return;
    }
    dispatch_group_async(proof_group(), proof_queue(), ^{
        record(finding_of(data, error), data, url);
    });
}

void
contents_proof_saved(NSURL *url, KPKCompositeKey *key, NSData *written, void (^failed)(NSString *reason))
{
    dispatch_group_async(proof_group(), proof_queue(), ^{
        @autoreleasepool {
            NSError *error = nil;
            NSData  *data  = [NSData dataWithContentsOfURL:url options:NSDataReadingUncached error:&error];
            if (data != nil) {
                char        sha256[VAULT_PROOF_HEX_SIZE], real[PATH_MAX];
                vault_proof known;
                vault_proof_fingerprint(data.bytes, data.length, sha256);
                if (realpath(url.fileSystemRepresentation, real) != NULL &&
                    vault_proof_find(sha256, real, &known) && known.sound) {
                    return;
                }
                error = open_error(data, key);
                proof_finding finding = finding_of(data, error);
                if (error != nil && (!is_key_error(error) || [data.SHA256Hash isEqualToData:written])) {
                    finding = proof_finding_damaged;
                }
                record(finding, data, url);
                if (error == nil || finding != proof_finding_damaged) {
                    return;
                }
            }
            NSString *reason = error.localizedDescription;
            dispatch_async(dispatch_get_main_queue(), ^{
                failed(reason);
            });
        }
    });
}

BOOL
contents_proof_finish(NSTimeInterval seconds)
{
    return dispatch_group_wait(proof_group(), dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC))) == 0;
}
