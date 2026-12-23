/* ===========================================================================
 * search_query.c — the search query language (implementation)
 *
 * Matching folds the note's title and body once and then runs every term
 * against those two strings — the reverse of the old one-needle matcher,
 * which folded the haystack per call.  A note with a dozen terms thrown at
 * it therefore still pays for exactly two casefolds.
 * =========================================================================== */

#include "search_query.h"

#include "shared_terms.h"

#include <stdlib.h>
#include <string.h>

/* ---------------------------------------------------------------------------
 * OnQueryTerm — one parsed term.
 *
 * Fields:
 *   text    — the term as typed, quotes stripped (owned).
 *   folded  — `text` casefolded, or NULL in case-sensitive mode (owned).
 *   negated — TRUE for a '-' term: the note must NOT contain it.
 * ------------------------------------------------------------------------- */
typedef struct {
    gchar    *text;
    gchar    *folded;
    gboolean  negated;
} OnQueryTerm;

/* ---------------------------------------------------------------------------
 * OnQuery — a parsed query (see search_query.h for the syntax).
 *
 * Fields:
 *   terms          — OnQueryTerm array, empty in regex mode.
 *   case_sensitive — selects raw or casefolded comparison.
 *   regex          — compiled pattern in regex mode, else NULL (GRegex is
 *                    immutable, so sharing one across threads is safe).
 *   highlight      — first positive term / the pattern, or NULL (owned).
 * ------------------------------------------------------------------------- */
struct OnQuery {
    GArray   *terms;
    gboolean  case_sensitive;
    GRegex   *regex;
    gchar    *highlight;
};

/* term_clear() — GArray clear function for one term's strings.            */
static void
term_clear(gpointer data)
{
    OnQueryTerm *t = data;
    g_free(t->text);
    g_free(t->folded);
}

OnQuery *
on_query_new(const gchar *text, gboolean case_sensitive,
             gboolean use_regex, GError **error)
{
    if (text == NULL)
        text = "";

    OnQuery *q = g_new0(OnQuery, 1);
    q->case_sensitive = case_sensitive;
    q->terms = g_array_new(FALSE, FALSE, sizeof(OnQueryTerm));
    g_array_set_clear_func(q->terms, term_clear);

    if (use_regex) {
        /* The pattern is compiled here rather than by the caller so a bad
         * one is reported before any searching starts.                    */
        q->regex = g_regex_new(text, case_sensitive ? 0 : G_REGEX_CASELESS,
                               0, error);
        if (q->regex == NULL) {
            on_query_free(q);
            return NULL;
        }
        if (*text != '\0')
            q->highlight = g_strdup(text);
        return q;
    }

    bool  negated;
    char *typed;
    while ((typed = shared_terms_next(&text, &negated)) != NULL) {
        OnQueryTerm t;
        t.negated = negated;
        t.text    = g_strdup(typed);
        t.folded  = case_sensitive ? NULL : g_utf8_casefold(typed, -1);
        g_array_append_val(q->terms, t);
        if (!negated && q->highlight == NULL)
            q->highlight = g_strdup(typed);
        free(typed);
    }
    return q;
}

void
on_query_free(OnQuery *q)
{
    if (q == NULL)
        return;
    if (q->regex != NULL)
        g_regex_unref(q->regex);
    g_array_free(q->terms, TRUE);
    g_free(q->highlight);
    g_free(q);
}

gboolean
on_query_is_empty(const OnQuery *q)
{
    if (q->regex != NULL)
        return q->highlight == NULL;         /* an empty pattern           */
    return q->terms->len == 0;
}

gboolean
on_query_matches(const OnQuery *q, const gchar *title, const gchar *body)
{
    if (q->regex != NULL)
        return (title != NULL && g_regex_match(q->regex, title, 0, NULL)) ||
               (body  != NULL && g_regex_match(q->regex, body,  0, NULL));

    if (q->terms->len == 0)
        return FALSE;                        /* nothing to match with      */

    /* Fold the note ONCE, whatever the term count.                        */
    gchar *fold_title = NULL;                /* owned folded copies, or    */
    gchar *fold_body  = NULL;                /* NULL when case-sensitive   */
    const gchar *hay_title = title;          /* what the terms are run     */
    const gchar *hay_body  = body;           /* against                    */
    if (!q->case_sensitive) {
        fold_title = (title != NULL) ? g_utf8_casefold(title, -1) : NULL;
        fold_body  = (body  != NULL) ? g_utf8_casefold(body,  -1) : NULL;
        hay_title  = fold_title;
        hay_body   = fold_body;
    }

    gboolean ok = TRUE;                      /* the note satisfies them all */
    for (guint i = 0; i < q->terms->len && ok; i++) {
        const OnQueryTerm *t = &g_array_index(q->terms, OnQueryTerm, i);
        const gchar *needle = q->case_sensitive ? t->text : t->folded;
        gboolean found =
            (hay_title != NULL && strstr(hay_title, needle) != NULL) ||
            (hay_body  != NULL && strstr(hay_body,  needle) != NULL);
        ok = (found != t->negated);
    }

    g_free(fold_title);
    g_free(fold_body);
    return ok;
}

const gchar *
on_query_highlight_term(const OnQuery *q)
{
    return q->highlight;
}
