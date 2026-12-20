/*
 * database_upgrade — what Vault counts as an up-to-date database, and how
 * it brings an older one up to date.
 *
 * Up to date means KDBX 4 with Argon2 key derivation at no less than
 * KeePassKit's default cost (64 MiB, 30 passes). Older means a KeePass 1
 * (.kdb) file, a KDBX 3.x file, a KDBX 4 file that still uses AES-KDF, or
 * Argon2 below that cost. Every cipher Vault offers (AES-256, ChaCha20,
 * Twofish) is current, so the cipher is never changed.
 *
 * New databases get the same key derivation, so a database Vault creates
 * is never offered an upgrade.
 */

#import <Foundation/Foundation.h>
#import "KeePassKit/KeePassKit.h"

/*
 * database_upgrade_recommended_kdf — the key derivation parameters an
 * upgrade sets: Argon2 at KeePassKit's defaults, keeping Argon2d for a
 * database that already uses it and choosing Argon2id otherwise. The salt
 * is fresh on every save, so the parameters carry none of their own.
 *
 * Inputs:
 *   current — the database's key derivation parameters (a KeePassKit
 *             variant dictionary); nil or unknown means Argon2id
 *
 * Output: the parameters to set on the database's metadata.
 */
NSDictionary *database_upgrade_recommended_kdf(NSDictionary *current);

/*
 * database_upgrade_set_recommended_kdf — set the recommended key
 * derivation on a database: for a new database, and to upgrade one.
 *
 * Inputs:
 *   meta_data — the database's metadata; its keyDerivationParameters are
 *               replaced with database_upgrade_recommended_kdf's
 */
void database_upgrade_set_recommended_kdf(KPKMetaData *meta_data);

/*
 * database_upgrade_is_needed — whether an unlocked database is older than
 * Vault's up-to-date format (see the top of this file).
 *
 * Inputs:
 *   tree — the unlocked database
 *
 * Output: YES when an upgrade would change its format or key derivation.
 */
BOOL database_upgrade_is_needed(KPKTree *tree);

/*
 * database_upgrade_describe_current — the format and key derivation of the
 * file a database was read from, for the upgrade offer: "KeePass 1 (.kdb)"
 * or, for example, "KDBX 3.1 with AES-KDF" or "KDBX 4.0 with Argon2d
 * (1 MiB, 2 passes)".
 *
 * Inputs:
 *   tree — the unlocked database
 *
 * Output: the description, in the user's language.
 */
NSString *database_upgrade_describe_current(KPKTree *tree);

/*
 * database_upgrade_describe_target — what an upgrade would make the
 * database, in the same words: "KDBX 4 with Argon2id (64 MiB, 30 passes)".
 *
 * Inputs:
 *   tree — the unlocked database
 *
 * Output: the description, in the user's language.
 */
NSString *database_upgrade_describe_target(KPKTree *tree);
