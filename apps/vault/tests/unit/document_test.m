/*
 * document_test — a new MPDocument: one made with -init has no tree and no
 * key and is not locked; an untitled one (-initWithType:error:, what File >
 * New makes) gets the template tree on Argon2id, so at the KDBX 4 minimum
 * version, unlocked and with no password or key file.  MacPass's
 * MPTestDocument, which expected KDB: KeePassKit starts a tree on AES-KDF.
 */

#import "check.h"

/*
 * check_empty_document — a document from -init.
 *
 * Inputs: none
 * Output: none
 */
static void
check_empty_document(void)
{
    MPDocument *document = [[MPDocument alloc] init];

    check(document != nil, @"empty: the document is made");
    check(document.tree == nil, @"empty: it has no tree");
    check(!document.encrypted, @"empty: it is not locked, having no tree");
    check(document.compositeKey == nil, @"empty: it has no key at all");
}

/*
 * check_untitled_document — a document from -initWithType:error:.
 *
 * Inputs: none
 * Output: none
 */
static void
check_untitled_document(void)
{
    MPDocument    *document = [[MPDocument alloc] initWithType:@"" error:nil];
    KPKFileVersion kdbx4    = { KPKDatabaseFormatKdbx, kKPKKdbxFileVersion4 };

    check(document != nil, @"untitled: the document is made");
    check(document.tree != nil, @"untitled: it has the template tree");
    check(KPKFileVersionCompare(kdbx4, document.tree.minimumVersion) == NSOrderedSame,
          @"untitled: the template tree, on Argon2id, needs KDBX 4");
    check(!document.encrypted, @"untitled: it is not locked");
    check(!document.compositeKey.hasKeys, @"untitled: it has no password or key file yet");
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
        check_empty_document();
        check_untitled_document();
        return check_result();
    }
}
