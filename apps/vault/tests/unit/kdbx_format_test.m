/*
 * kdbx_format_test — the KDBX version and key derivation Vault writes,
 * checked against KeePassXC's rules: a new database is KDBX 4 with
 * Argon2id; saving never writes a lower KDBX version than the file had;
 * a moved entry or group keeps its previous parent group, which makes the
 * file KDBX 4.1 and is written only there; database_upgrade's verdicts
 * and descriptions for each kind of older file; and Argon2's benchmark.
 */

#import "check.h"
#import "MPConstants.h"
#import "database_upgrade.h"

/*
 * version — a KDBX file version, for comparing.
 *
 * Inputs:
 *   number — the version, such as kKPKKdbxFileVersion4_1
 *
 * Output: the KDBX file version.
 */
static KPKFileVersion
version(uint32_t number)
{
    return KPKMakeFileVersion(KPKDatabaseFormatKdbx, number);
}

/*
 * same_version — whether two file versions are equal.
 *
 * Inputs:
 *   a, b — the versions
 *
 * Output: YES when format and version match.
 */
static BOOL
same_version(KPKFileVersion a, KPKFileVersion b)
{
    return KPKFileVersionCompare(a, b) == NSOrderedSame;
}

/*
 * round_trip — encrypt a tree as KDBX with the samples' password and read
 * it back, as saving and reopening a file does.
 *
 * Inputs:
 *   tree — the tree to write
 *
 * Output: the tree read back (its fileVersion is what was written), or nil.
 */
static KPKTree *
round_trip(KPKTree *tree)
{
    NSError *error = nil;
    NSData  *data  = [tree encryptWithKey:check_password_key(@"1234") format:KPKDatabaseFormatKdbx error:&error];
    KPKTree *back  = data ? [[KPKTree alloc] initWithData:data key:check_password_key(@"1234") error:&error] : nil;

    check(back != nil, [NSString stringWithFormat:@"round trip: written and read back%@",
                                                  error ? [@": " stringByAppendingString:error.localizedDescription] : @""]);
    return back;
}

/*
 * check_new_database — a new document starts on Argon2id at the default
 * cost, so it saves as KDBX 4 and is never offered an upgrade.
 *
 * Inputs: none
 * Output: none
 */
static void
check_new_database(void)
{
    NSError    *error    = nil;
    MPDocument *document = [[MPDocument alloc] initWithType:MPKdbxDocumentUTI error:&error];
    KPKKeyDerivation *kdf = [KPKKeyDerivation keyDerivationWithParameters:document.tree.metaData.keyDerivationParameters];

    check([kdf isMemberOfClass:KPKArgon2IDKeyDerivation.class], @"new: a new database uses Argon2id");
    check(((KPKArgon2DKeyDerivation *)kdf).memory == 64 * 1024 * 1024 && ((KPKArgon2DKeyDerivation *)kdf).iterations == 30
              && ((KPKArgon2DKeyDerivation *)kdf).threads == 4,
          @"new: at 64 MiB, 30 passes, 4 lanes");
    check(same_version(document.tree.kdbxWriteVersion, version(kKPKKdbxFileVersion4)), @"new: it is written as KDBX 4.0");

    KPKTree *back = round_trip(document.tree);
    check(same_version(back.fileVersion, version(kKPKKdbxFileVersion4)), @"new: read back, the file is KDBX 4.0");
    check(!database_upgrade_is_needed(back), @"new: it is not offered an upgrade");
}

/*
 * check_no_downgrade — a tree read from a KDBX 4.1 file is written as
 * 4.1 even when nothing in it needs more than 3.1, while a tree with no
 * file behind it is written as the lowest version its contents allow.
 * A KDB file version does not raise a KDBX write.
 *
 * Inputs: none
 * Output: none
 */
static void
check_no_downgrade(void)
{
    KPKTree *tree = [[KPKTree alloc] initWithTemplateContents];

    check(same_version(tree.kdbxWriteVersion, version(kKPKKdbxFileVersion3)),
          @"no downgrade: an AES-KDF tree with no file is written as KDBX 3.1");
    tree.fileVersion = version(kKPKKdbxFileVersion4_1);
    check(same_version(tree.kdbxWriteVersion, version(kKPKKdbxFileVersion4_1)),
          @"no downgrade: read from a 4.1 file, it is written as 4.1");
    check(same_version(((KPKTree *)[tree copy]).fileVersion, version(kKPKKdbxFileVersion4_1)),
          @"no downgrade: a copy (what Vault saves) keeps the file version");
    KPKTree *back = round_trip(tree);
    check(same_version(back.fileVersion, version(kKPKKdbxFileVersion4_1)), @"no downgrade: the file written is 4.1");

    tree.fileVersion = KPKMakeFileVersion(KPKDatabaseFormatKdb, kKPKKdbFileVersion);
    check(same_version(tree.kdbxWriteVersion, version(kKPKKdbxFileVersion3)),
          @"no downgrade: a KDB file version leaves a KDBX write at 3.1");
}

/*
 * moved_tree — a template tree in which one entry or one group has been
 * moved from one group to another, as dragging it in the outline does.
 *
 * Inputs:
 *   move_entry — YES to move an entry, NO to move a group
 *   node       — set to the moved node
 *   from       — set to the group it came from
 *
 * Output: the tree.
 */
static KPKTree *
moved_tree(BOOL move_entry, KPKNode **node, KPKGroup **from)
{
    KPKTree  *tree = [[KPKTree alloc] initWithTemplateContents];
    KPKGroup *a    = tree.root.groups[0];
    KPKNode  *made = move_entry ? (KPKNode *)[tree createEntry:a] : (KPKNode *)[tree createGroup:a];

    [made addToGroup:a];
    [made moveToGroup:tree.root.groups[1]];
    *node = made;
    *from = a;
    return tree;
}

/*
 * check_previous_parent — moving an entry or a group records where it
 * came from; that is KDBX 4.1 data, so either move makes the file 4.1,
 * which keeps it, and a tree with no moves never carries the element.
 *
 * Inputs: none
 * Output: none
 */
static void
check_previous_parent(void)
{
    KPKTree  *unmoved = [[KPKTree alloc] initWithTemplateContents];
    NSString *xml     = [[NSString alloc] initWithData:unmoved.xmlData encoding:NSUTF8StringEncoding];
    check(![xml containsString:@"PreviousParentGroup"], @"previous parent: a tree with no moves writes none");
    check(same_version(unmoved.kdbxWriteVersion, version(kKPKKdbxFileVersion3)), @"previous parent: and stays KDBX 3.1");

    KPKNode  *entry = nil;
    KPKGroup *from  = nil;
    KPKTree  *tree  = moved_tree(YES, &entry, &from);
    check(same_version(tree.kdbxWriteVersion, version(kKPKKdbxFileVersion4_1)),
          @"previous parent: moving an entry makes the file KDBX 4.1");
    KPKTree *back = round_trip(tree);
    check([[back.root entryForUUID:entry.uuid].previousParent isEqual:from.uuid],
          @"previous parent: a moved entry's previous parent is saved and read back");

    KPKNode *group = nil;
    tree = moved_tree(NO, &group, &from);
    check(same_version(tree.kdbxWriteVersion, version(kKPKKdbxFileVersion4_1)),
          @"previous parent: moving a group makes the file KDBX 4.1");
    back = round_trip(tree);
    check([[back.root groupForUUID:group.uuid].previousParent isEqual:from.uuid],
          @"previous parent: a moved group's previous parent is saved and read back");
}

/*
 * check_upgrade_verdicts — which databases database_upgrade calls older,
 * what it says about them, and what the upgrade sets: the KeePass 1 and
 * KeePass 2 samples (KDBX 3.1, AES-KDF), a KDBX 4 file on AES-KDF, and
 * MacPass's old Argon2d default of 1 MiB and 2 passes.
 *
 * Inputs: none
 * Output: none
 */
static void
check_upgrade_verdicts(void)
{
    MPDocument *kdb = check_open_sample(@"test_password_1234.kdb");
    if (check_unlock(kdb)) {
        check(database_upgrade_is_needed(kdb.tree), @"upgrade: a KeePass 1 database is offered one");
        check_str(database_upgrade_describe_current(kdb.tree), @"KeePass 1 (.kdb)", @"upgrade: KeePass 1 is named");
    }

    MPDocument *kdbx = check_open_sample(@"test_password_1234.kdbx");
    if (!check_unlock(kdbx)) {
        return;
    }
    KPKTree *tree = kdbx.tree;
    check(database_upgrade_is_needed(tree), @"upgrade: a KDBX 3.1 database is offered one");
    check_str(database_upgrade_describe_current(tree), @"KDBX 3.1 with AES-KDF", @"upgrade: KDBX 3.1 is described");
    check_str(database_upgrade_describe_target(tree), @"KDBX 4 with Argon2id (64 MiB, 30 passes)",
              @"upgrade: the target is described");

    tree.fileVersion = version(kKPKKdbxFileVersion4);
    check(database_upgrade_is_needed(tree), @"upgrade: KDBX 4 on AES-KDF is offered one");

    KPKArgon2DKeyDerivation *weak = [[KPKArgon2DKeyDerivation alloc] initWithParameters:[KPKArgon2DKeyDerivation defaultParameters]];
    weak.memory     = 1024 * 1024;
    weak.iterations = 2;
    tree.metaData.keyDerivationParameters = weak.parameters;
    check(database_upgrade_is_needed(tree), @"upgrade: Argon2d at 1 MiB, 2 passes is offered one");
    check_str(database_upgrade_describe_current(tree), @"KDBX 4.0 with Argon2d (1 MiB, 2 passes)",
              @"upgrade: weak Argon2 is described with its cost");

    weak.memory     = 256 * 1024 * 1024;
    weak.iterations = 8;
    tree.metaData.keyDerivationParameters = weak.parameters;
    check(!database_upgrade_is_needed(tree), @"upgrade: more memory and fewer passes, at no less work, is current");

    weak.memory     = 32 * 1024 * 1024;
    weak.iterations = 100;
    tree.metaData.keyDerivationParameters = weak.parameters;
    check(database_upgrade_is_needed(tree), @"upgrade: less than 64 MiB is offered one, however many passes");

    database_upgrade_set_recommended_kdf(tree.metaData);
    KPKKeyDerivation *kdf = [KPKKeyDerivation keyDerivationWithParameters:tree.metaData.keyDerivationParameters];
    check([kdf isMemberOfClass:KPKArgon2DKeyDerivation.class], @"upgrade: an Argon2d database stays Argon2d");
    check(!database_upgrade_is_needed(tree), @"upgrade: once upgraded, it is current");
}

/*
 * derive_seconds — how long one key derivation takes with some
 * parameters, as unlocking the database would.
 *
 * Inputs:
 *   kdf — the key derivation; given a fresh salt
 *
 * Output: the seconds it took, or -1 when it failed.
 */
static double
derive_seconds(KPKKeyDerivation *kdf)
{
    /* Default parameters carry no salt: saving adds one, and so does this. */
    [kdf randomize];
    NSDate *start = [NSDate date];
    NSData *key   = [kdf deriveData:[@"1234" dataUsingEncoding:NSUTF8StringEncoding]];
    return key ? -start.timeIntervalSinceNow : -1;
}

/*
 * check_argon2_benchmark — Argon2's benchmark finds the iterations for a
 * delay at the key derivation's own memory and threads (here 16 MiB and
 * 2, for half a second), and a derivation with them takes about that
 * long; invalid parameters give 0. The bounds are loose, as the machine
 * may be busy.
 *
 * Inputs: none
 * Output: none
 */
static void
check_argon2_benchmark(void)
{
    KPKArgon2DKeyDerivation *kdf = [[KPKArgon2IDKeyDerivation alloc] initWithParameters:[KPKArgon2IDKeyDerivation defaultParameters]];
    kdf.memory  = 16 * 1024 * 1024;
    kdf.threads = 2;

    __block uint64_t iterations = UINT64_MAX;
    [kdf iterationsForDelay:0.5 completionHandler:^(uint64_t found) {
        iterations = found;
    }];
    check(check_wait(^BOOL {
        return iterations != UINT64_MAX;
    }, 30.0), @"benchmark: Argon2's benchmark finishes");
    check(iterations > 1, [NSString stringWithFormat:@"benchmark: it finds more than one iteration (%llu)", iterations]);
    check(kdf.iterations == 30 && kdf.memory == 16 * 1024 * 1024, @"benchmark: the measured key derivation is not changed");

    kdf.iterations = iterations;
    double seconds = derive_seconds(kdf);
    check(seconds > 0.15 && seconds < 1.5,
          [NSString stringWithFormat:@"benchmark: a derivation with them takes about half a second (%.2f s)", seconds]);

    kdf.threads = 0;
    iterations  = UINT64_MAX;
    [kdf iterationsForDelay:0.5 completionHandler:^(uint64_t found) {
        iterations = found;
    }];
    check(check_wait(^BOOL {
        return iterations != UINT64_MAX;
    }, 10.0) && iterations == 0, @"benchmark: invalid parameters (no threads) give 0");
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
        check_new_database();
        check_no_downgrade();
        check_previous_parent();
        check_upgrade_verdicts();
        check_argon2_benchmark();
        return check_result();
    }
}
