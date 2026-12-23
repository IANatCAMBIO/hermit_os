/*
 * terms_test.c — the search language (src/shared_terms.h).
 */

#include "shared_terms.h"
#include "test_check.h"

#include <stdlib.h>

/*
 * split — a query's terms in one string.
 *
 * Inputs:
 *   query — the query
 *
 * Output:
 *   each term in brackets, an excluded one after a '-'; static.
 */
static const char *
split(const char *query)
{
    static char all[256];
    char       *term;
    bool        exclude;
    all[0] = '\0';
    while ((term = shared_terms_next(&query, &exclude)) != NULL) {
        snprintf(all + strlen(all), sizeof all - strlen(all), "%s[%s]", exclude ? "-" : "", term);
        free(term);
    }
    return all;
}

/*
 * main — run the checks.
 *
 * Output:
 *   0 when every check passed.
 */
int
main(void)
{
    check_str(split("  cats \t dogs\n"), "[cats][dogs]", "words");
    check_str(split("a\u00a0b\u3000c"), "[a][b][c]", "any of Unicode's spaces separates");
    check_str(split("\"black cat\" -\"wet dog\""), "[black cat]-[wet dog]", "phrases, one excluded");
    check_str(split("\u201cblack cat\u201d x"), "[black cat][x]", "curly quotes");
    check_str(split("cat\"a log\"s \"open en"), "[cata logs][open en]", "quotes inside a term, and one left open");
    check_str(split("-cats well-known \"-x\""), "-[cats][well-known][-x]", "a dash excludes only at the start of a term");
    check_str(split("\"\" -\"\" - x -"), "[x]", "an empty term is none");
    check_str(split(""), "", "an empty query");
    check_str(split("na\u00efve \u65e5\u672c"), "[na\u00efve][\u65e5\u672c]", "other characters stay whole");
    return check_result();
}
