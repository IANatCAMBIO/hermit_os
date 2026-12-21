/*
 * database_loading_test — MPDocument loads the two sample databases
 * (password 1234), each opened as Vault opens a file (type read from the
 * contents): the KeePass 1 (.kdb) one unlocks with the right password and
 * keeps the KDB format, refuses a wrong password with an error, and the
 * KeePass 2 (.kdbx) one unlocks and has a KDBX tree.  MacPass's
 * MPDatabaseLoading, with its commented-out KDBX check restored.
 */

#import "check.h"
#import "MPConstants.h"

/*
 * check_kdb — the KeePass 1 sample is read as a KDB file, unlocks with
 * 1234, and its tree keeps the KDB format (loading it does not raise the
 * minimum version).
 *
 * Inputs: none
 * Output: none
 */
static void
check_kdb(void)
{
    MPDocument    *document = check_open_sample(@"test_password_1234.kdb");
    KPKFileVersion kdb      = { KPKDatabaseFormatKdb, kKPKKdbFileVersion };

    check_str(document.fileType, MPKdbDocumentUTI, @"kdb: the file is read as a KDB database");
    if (check_unlock(document)) {
        check(KPKFileVersionCompare(kdb, document.tree.minimumVersion) == NSOrderedSame,
              @"kdb: the tree's minimum version stays KDB");
    }
}

/*
 * check_kdb_wrong_password — a wrong password does not unlock the KeePass 1
 * sample and says why.
 *
 * Inputs: none
 * Output: none
 */
static void
check_kdb_wrong_password(void)
{
    MPDocument *document = check_open_sample(@"test_password_1234.kdb");
    NSError    *error    = nil;

    check(![document unlockWithPassword:check_password_key(@"123") keyFileURL:nil error:&error],
          @"kdb: a wrong password does not unlock it");
    check(error != nil, @"kdb: a wrong password gives an error");
    check(document.encrypted && document.tree == nil, @"kdb: it stays locked");
}

/*
 * check_kdbx — the KeePass 2 sample is read as a KDBX file, unlocks with
 * 1234 and has a KDBX tree.
 *
 * Inputs: none
 * Output: none
 */
static void
check_kdbx(void)
{
    MPDocument *document = check_open_sample(@"test_password_1234.kdbx");

    check_str(document.fileType, MPKdbxDocumentUTI, @"kdbx: the file is read as a KDBX database");
    if (check_unlock(document)) {
        check(document.tree.minimumVersion.format == KPKDatabaseFormatKdbx, @"kdbx: the tree is a KDBX tree");
        check(document.unlockCount == 1, @"kdbx: the unlock is counted once");
    }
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
        check_kdb();
        check_kdb_wrong_password();
        check_kdbx();
        return check_result();
    }
}
