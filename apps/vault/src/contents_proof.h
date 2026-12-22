/*
 * contents_proof — Vault proves its database's contents and records it for
 * Hermit OS Database Manager (lib/vault_proof/src/vault_proof.h).
 *
 * The manager looks after the file without its password, so a changed byte
 * inside the encrypted data is out of its sight. Vault has the key: opening
 * a KDBX 4 file checks a keyed checksum over every block. What it finds is
 * recorded in the shared database beside the file's SHA-256 when a database is unlocked, and after
 * each save, for which the file is read back from disk and opened again.
 *
 * Only KDBX 4 files are recorded: KeePassKit leaves out a KDBX 3 block
 * whose checksum fails and carries on, and KeePass 1 has none, so opening
 * one of those proves nothing.
 *
 * The work is done on a queue of its own, one file at a time; a key is held
 * only until its file has been read back, about as long as an unlock takes.
 */

#import <Foundation/Foundation.h>
#import "KeePassKit/KeePassKit.h"

/*
 * contents_proof_unlocked — record what an unlock showed: sound contents
 * when it worked, damaged ones when the key was right (the header's keyed
 * checksum held) and a block's was not. Nothing for any other failure, a
 * wrong password above all.
 *
 * Inputs:
 *   data  — the file's content, as it was opened
 *   url   — the file; nil (a database never saved) records nothing
 *   error — why it did not open, or nil when it did
 */
void contents_proof_unlocked(NSData *data, NSURL *url, NSError *error);

/*
 * contents_proof_saved — read a file just saved back from disk, open it
 * and record what that showed. A file already proved as it stands is not
 * opened again. One that another program has replaced since, and that the
 * key does not open, is left alone: it is not what was saved.
 *
 * Inputs:
 *   url     — the file
 *   key     — the key it was saved with
 *   written — the SHA-256 of what was written
 *   failed  — called on the main queue when the file cannot be read back or
 *             does not open, with the reason
 */
void contents_proof_saved(NSURL *url, KPKCompositeKey *key, NSData *written, void (^failed)(NSString *reason));

/*
 * contents_proof_finish — wait for the work under way, so that a database
 * saved by quitting is proved too.
 *
 * Inputs:
 *   seconds — the longest to wait; what is not done by then is not recorded
 *
 * Output: YES when everything was done.
 */
BOOL contents_proof_finish(NSTimeInterval seconds);
