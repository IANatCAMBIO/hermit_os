/*
 * index_path_test — -[NSIndexPath containsIndexPath:] (Vault's outline uses
 * it to tell whether one node lies under another): a path contains itself
 * and every path below it, and neither of two diverging paths contains the
 * other.  MacPass's MPTestIndexPathAdditions.
 */

#import "check.h"
#import "NSIndexPath+MPAdditions.h"

/*
 * index_path — an index path from a list of indexes.
 *
 * Inputs:
 *   indexes — the indexes
 *   count   — how many there are
 *
 * Output: the path.
 */
static NSIndexPath *
index_path(const NSUInteger *indexes, NSUInteger count)
{
    return [[NSIndexPath alloc] initWithIndexes:indexes length:count];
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

        const NSUInteger diverging_a[] = { 0, 1, 2, 3 };
        const NSUInteger diverging_b[] = { 0, 1, 3 };
        NSIndexPath *a = index_path(diverging_a, 4);
        NSIndexPath *b = index_path(diverging_b, 3);
        check(![a containsIndexPath:b], @"0.1.2.3 does not contain 0.1.3");
        check(![b containsIndexPath:a], @"0.1.3 does not contain 0.1.2.3");

        const NSUInteger child[]  = { 0, 2, 3 };
        const NSUInteger parent[] = { 0, 2 };
        NSIndexPath *c = index_path(child, 3);
        NSIndexPath *p = index_path(parent, 2);
        check(![c containsIndexPath:p], @"0.2.3 does not contain its parent 0.2");
        check([p containsIndexPath:c], @"0.2 contains its child 0.2.3");

        const NSUInteger same[] = { 10, 1, 3 };
        NSIndexPath *s1 = index_path(same, 3);
        NSIndexPath *s2 = index_path(same, 3);
        check([s1 containsIndexPath:s2] && [s2 containsIndexPath:s1], @"10.1.3 contains an equal path, both ways");

        return check_result();
    }
}
