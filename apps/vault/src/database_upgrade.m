/*
 * database_upgrade — what Vault counts as an up-to-date database, and how
 * it brings an older one up to date (see database_upgrade.h).
 */

#import "database_upgrade.h"
#import "vault_ui.h"

#define UPGRADE_STRING(key, english) VAULT_UI_STRING(@"Localizable", key, english)

static const uint64_t mebibyte = 1024 * 1024;

/*
 * recommended_argon2 — KeePassKit's default Argon2id, the cost every
 * Argon2 database is measured against.
 *
 * Inputs: none
 * Output: a key derivation holding the default parameters.
 */
static KPKArgon2DKeyDerivation *
recommended_argon2(void)
{
    return [[KPKArgon2IDKeyDerivation alloc] initWithParameters:[KPKArgon2IDKeyDerivation defaultParameters]];
}

/*
 * describe_kdf — a key derivation in words: "AES-KDF", or Argon2's
 * variant with its memory and passes, "Argon2id (64 MiB, 30 passes)".
 *
 * Inputs:
 *   parameters — key derivation parameters (a KeePassKit variant
 *                dictionary)
 *
 * Output: the description, in the user's language.
 */
static NSString *
describe_kdf(NSDictionary *parameters)
{
    KPKKeyDerivation *kdf = [KPKKeyDerivation keyDerivationWithParameters:parameters];

    if ([kdf isKindOfClass:KPKArgon2DKeyDerivation.class]) {
        KPKArgon2DKeyDerivation *argon2 = (KPKArgon2DKeyDerivation *)kdf;
        NSString *memory = argon2.memory < mebibyte
            ? [NSString stringWithFormat:UPGRADE_STRING(@"UPGRADE_MEMORY_KIB", @"%llu KiB"), argon2.memory / 1024]
            : [NSString stringWithFormat:UPGRADE_STRING(@"UPGRADE_MEMORY_MIB", @"%llu MiB"), argon2.memory / mebibyte];
        return [NSString stringWithFormat:UPGRADE_STRING(@"UPGRADE_ARGON2_DESCRIPTION", @"%@ (%@, %llu passes)"),
                                          argon2.name, memory, argon2.iterations];
    }
    if ([kdf isKindOfClass:KPKAESKeyDerivation.class]) {
        return UPGRADE_STRING(@"UPGRADE_AES_KDF", @"AES-KDF");
    }
    return UPGRADE_STRING(@"UPGRADE_UNKNOWN_KDF", @"an unknown key derivation");
}

NSDictionary *
database_upgrade_recommended_kdf(NSDictionary *current)
{
    KPKKeyDerivation *kdf = current ? [KPKKeyDerivation keyDerivationWithParameters:current] : nil;

    /* KPKArgon2IDKeyDerivation is a KPKArgon2DKeyDerivation: either keeps its own class. */
    Class argon2 = [kdf isKindOfClass:KPKArgon2DKeyDerivation.class] ? kdf.class : KPKArgon2IDKeyDerivation.class;
    return [argon2 defaultParameters];
}

void
database_upgrade_set_recommended_kdf(KPKMetaData *meta_data)
{
    meta_data.keyDerivationParameters = database_upgrade_recommended_kdf(meta_data.keyDerivationParameters);
}

BOOL
database_upgrade_is_needed(KPKTree *tree)
{
    if (tree.fileVersion.format == KPKDatabaseFormatKdb) {
        return YES;
    }
    /* AES-KDF: every KDBX 3.x file, and KDBX 4 files that kept it. */
    KPKKeyDerivation *kdf = [KPKKeyDerivation keyDerivationWithParameters:tree.metaData.keyDerivationParameters];
    if (![kdf isKindOfClass:KPKArgon2DKeyDerivation.class]) {
        return YES;
    }
    /*
     * Argon2 below the default cost, such as MacPass's old default of 1 MiB
     * and 2 passes. More memory with fewer passes is fine, as long as the
     * memory and the total work both reach the default.
     */
    KPKArgon2DKeyDerivation *argon2      = (KPKArgon2DKeyDerivation *)kdf;
    KPKArgon2DKeyDerivation *recommended = recommended_argon2();
    return argon2.memory < recommended.memory ||
           argon2.memory * argon2.iterations < recommended.memory * recommended.iterations;
}

NSString *
database_upgrade_describe_current(KPKTree *tree)
{
    KPKFileVersion version = tree.fileVersion;

    if (version.format == KPKDatabaseFormatKdb) {
        return UPGRADE_STRING(@"UPGRADE_KDB_DESCRIPTION", @"KeePass 1 (.kdb)");
    }
    return [NSString stringWithFormat:UPGRADE_STRING(@"UPGRADE_KDBX_DESCRIPTION", @"KDBX %lu.%lu with %@"),
                                      (unsigned long)(version.version >> 16), (unsigned long)(version.version & 0xFFFF),
                                      describe_kdf(tree.metaData.keyDerivationParameters)];
}

NSString *
database_upgrade_describe_target(KPKTree *tree)
{
    NSDictionary *kdf = database_upgrade_recommended_kdf(tree.metaData.keyDerivationParameters);
    return [NSString stringWithFormat:UPGRADE_STRING(@"UPGRADE_TARGET_DESCRIPTION", @"KDBX 4 with %@"), describe_kdf(kdf)];
}
