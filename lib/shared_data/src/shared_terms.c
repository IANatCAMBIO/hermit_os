/*
 * shared_terms.c — see shared_terms.h.
 *
 * The scan is by bytes: every character it looks for is matched as its
 * whole UTF-8 sequence, and no such sequence begins inside another.
 */

#include "shared_terms.h"

#include <stdlib.h>
#include <string.h>

/* What separates terms, and what quotes: ASCII's, then the rest of
 * Unicode's spaces (a query pasted from a document may carry them) and the
 * curly quotes macOS types.                                                */
static const char *const spaces[] = {
    " ", "\t", "\n", "\v", "\f", "\r",
    "\u00a0", "\u1680", "\u2000", "\u2001", "\u2002", "\u2003", "\u2004", "\u2005", "\u2006",
    "\u2007", "\u2008", "\u2009", "\u200a", "\u2028", "\u2029", "\u202f", "\u205f", "\u3000", NULL,
};
static const char *const quotes[] = { "\"", "\u201c", "\u201d", NULL };

/*
 * length_of_any — whether the text starts with one of some characters.
 *
 * Inputs:
 *   text       — the text
 *   characters — the characters, NULL last
 *
 * Output:
 *   its length in bytes, or 0.
 */
static size_t
length_of_any(const char *text, const char *const *characters)
{
    for (; *characters != NULL; characters++) {
        size_t length = strlen(*characters);
        if (strncmp(text, *characters, length) == 0) {
            return length;
        }
    }
    return 0;
}

/* shared_terms_next — documented in shared_terms.h.                        */
char *
shared_terms_next(const char **query, bool *exclude)
{
    const char *at   = *query;
    char       *term = malloc(strlen(at) + 1);
    size_t      size = 0, skip;

    while (term != NULL && *at != '\0' && size == 0) {
        while ((skip = length_of_any(at, spaces)) > 0) {
            at += skip;
        }
        *exclude = *at == '-';
        at += *exclude;
        for (bool quoted = false; *at != '\0' && (quoted || length_of_any(at, spaces) == 0);) {
            if ((skip = length_of_any(at, quotes)) > 0) {
                quoted = !quoted;
                at += skip;
            } else {
                term[size++] = *at++;
            }
        }
    }
    *query = at;
    if (size == 0) {
        free(term);
        return NULL;
    }
    term[size] = '\0';
    return term;
}
