/*
 * shared_terms.h — the search language of Notes and Tasks: a query split
 * into terms.  Plain C, and nothing of the database.
 *
 *   cats dogs        two terms: both must be there
 *   "black cat"      one term, the space included
 *   -cats            a term that must NOT be there; so is -"black cat"
 *
 * Whitespace, Unicode's too, separates terms.  Quotes, straight or curly,
 * may open and close anywhere in a term and are dropped; one left open runs
 * to the end, so a phrase filters sensibly while it is being typed.  A '-'
 * excludes only at the start of a term: in "well-known" it is ordinary text.
 * An empty term ("", or a '-' with nothing after it yet) is none; to look
 * for a leading '-', quote it.
 */

#ifndef SHARED_TERMS_H
#define SHARED_TERMS_H

#include <stdbool.h>

/*
 * shared_terms_next — take the next term off a query.
 *
 * Inputs:
 *   query   — in: the rest of the query, UTF-8; out: what follows the term
 *   exclude — out: whether the term must be absent
 *
 * Output:
 *   the term, as typed but for its quotes (free); NULL when there is none
 *   left.
 */
char *shared_terms_next(const char **query, bool *exclude);

#endif /* SHARED_TERMS_H */
