/*
 * contents_proof_test — what Vault records about its database's contents
 * (contents_proof.h), on scratch copies: nothing for a KDBX 3.1 file; a
 * proof of the very bytes on disk after a save as KDBX 4 and after an
 * unlock; nothing for a wrong password; a changed byte inside the encrypted
 * data recorded as damage; a saved file that was damaged on its way to the
 * disk reported, one another program replaced left alone.
 */

#import "check.h"
#import "MPConstants.h"
#import "contents_proof.h"
#import "database_upgrade.h"
#import "NSData+CommonCrypto.h"
#import "vault_proof.h"

/*
 * proof_of — the proof of a file as it is on disk now, once the work under
 * way is done.
 *
 * Inputs:
 *   url   — the file
 *   proof — out: the proof
 *
 * Output: YES when there is one.
 */
static BOOL
proof_of(NSURL *url, vault_proof *proof)
{
    char    sha256[VAULT_PROOF_HEX_SIZE], real[PATH_MAX];
    NSData *data = [NSData dataWithContentsOfURL:url];
    vault_proof_fingerprint(data.bytes, data.length, sha256);
    return contents_proof_finish(30.0) && realpath(url.fileSystemRepresentation, real) != NULL
        && vault_proof_find(sha256, real, proof);
}

/*
 * save — save a document and wait for it.
 *
 * Inputs:
 *   document  — the unlocked document
 *   url       — where to
 *   operation — how
 *
 * Output: YES when it was saved.
 */
static BOOL
save(MPDocument *document, NSURL *url, NSSaveOperationType operation)
{
    __block BOOL done = NO, saved = NO;
    [document saveToURL:url ofType:MPKdbxDocumentUTI forSaveOperation:operation completionHandler:^(NSError *error) {
        saved = error == nil;
        done  = YES;
    }];
    check_wait(^bool {
        return done;
    }, 30.0);
    return saved;
}

/*
 * read_back — contents_proof_saved on a file, waited for.
 *
 * Inputs:
 *   url      — the file
 *   password — the password of the key it was saved with
 *   written  — the content that was written
 *
 * Output: YES when it was reported as failed.
 */
static BOOL
read_back(NSURL *url, NSString *password, NSData *written)
{
    __block BOOL failed = NO;
    contents_proof_saved(url, check_password_key(password), written.SHA256Hash, ^(NSString *reason) {
        failed = reason.length > 0;
    });
    contents_proof_finish(30.0);
    check_spin(0.1);
    return failed;
}

/*
 * check_damage — damage inside the encrypted data of a KDBX 4 file.
 *
 * Inputs:
 *   good — a sound KDBX 4 file with the samples' password
 *
 * Output: none
 */
static void
check_damage(NSURL *good)
{
    vault_proof    proof;
    NSData        *sound   = [NSData dataWithContentsOfURL:good];
    NSMutableData *flipped = [sound mutableCopy];
    NSURL         *url     = check_scratch_url(@"damaged.kdbx");
    /* The last block's data ends 36 bytes before the file does. */
    ((unsigned char *)flipped.mutableBytes)[flipped.length - 60] ^= 1;
    [flipped writeToURL:url atomically:YES];

    MPDocument *document = check_open_url(url);
    check(![document unlockWithPassword:check_password_key(@"1234") keyFileURL:nil error:NULL]
              && proof_of(url, &proof) && !proof.sound,
          @"damage: a changed byte is found on unlock and recorded");
    check(read_back(url, @"1234", sound), @"damage: a save that reached the disk changed is reported");

    [[sound subdataWithRange:NSMakeRange(0, 40)] writeToURL:url atomically:YES];
    check(read_back(url, @"1234", sound), @"damage: a save cut to a stub is reported");
    [[sound subdataWithRange:NSMakeRange(0, sound.length - 60)] writeToURL:url atomically:YES];
    check(read_back(url, @"1234", sound), @"damage: a save cut short near its end is reported");
    [NSFileManager.defaultManager removeItemAtURL:url error:NULL];
    check(read_back(url, @"1234", sound), @"damage: a file that is not there is reported");

    [sound writeToURL:url atomically:YES];
    check(!read_back(url, @"another", flipped) && !proof_of(url, &proof),
          @"replaced: a file another program saved with another key is left alone");
}

/*
 * main — run the checks.
 *
 * Inputs: none used
 * Output: 0 when every check passed, 1 otherwise.
 */
int
main(int argc, const char *argv[])
{
    @autoreleasepool {
        check_setup();
        check_launch_app();
        vault_proof proof;
        MPDocument *document = check_open_sample(@"test_password_1234.kdbx");
        check_unlock(document);
        check(!proof_of(document.fileURL, &proof), @"KDBX 3.1: opening one proves nothing");

        database_upgrade_set_recommended_kdf(document.tree.metaData);
        NSURL *url = document.fileURL;
        check(save(document, url, NSSaveOperation) && proof_of(url, &proof) && proof.sound,
              @"save: the file is read back and proved");
        int64_t saved_at = proof.when;
        NSURL  *copy     = check_scratch_url(@"copy.kdbx");
        check(save(document, copy, NSSaveToOperation) && !proof_of(copy, &proof), @"save: a copy elsewhere is not");
        [document close];

        check_spin(1.1);                 /* the time is in whole seconds */
        document = check_open_url(url);
        check(![document unlockWithPassword:check_password_key(@"wrong") keyFileURL:nil error:NULL]
                  && proof_of(url, &proof) && proof.sound && proof.when == saved_at,
              @"unlock: a wrong password records nothing");
        check_unlock(document);
        check(proof_of(url, &proof) && proof.sound && proof.when > saved_at, @"unlock: the file is proved again");
        [document close];

        check_damage(url);
        return check_result();
    }
}
