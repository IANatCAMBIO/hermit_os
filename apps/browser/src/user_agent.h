/*
 * user_agent — the identities the browser can present to sites.  Some
 * sites refuse or cut down a browser they do not recognise, so Settings
 * lets the user appear as Safari, Chrome, Firefox or Edge, or send a
 * string of their own.  The browser's own and Safari's carry the installed
 * Safari's version, which the caller reads and passes in, so sites never
 * see an out-of-date Safari.
 *
 * Plain C, no allocation: the table is static, and a string built with
 * the Safari version is written into the caller's buffer.
 */

#ifndef BROWSER_USER_AGENT_H
#define BROWSER_USER_AGENT_H

#include <stddef.h>

/* One identity: its id (the BROWSER_SETTING_USER_AGENT value), its name
 * as Settings shows it, and the User-Agent string sent — NULL for the
 * browser's own (WebKit's, with browser_user_agent_app_name appended), for
 * Safari's (built with the Safari version) and for the custom entry, whose
 * string is the user's. */
typedef struct {
    const char *id;
    const char *name;
    const char *string;
} browser_user_agent;

#define BROWSER_USER_AGENT_DEFAULT "browser"
#define BROWSER_USER_AGENT_CUSTOM  "custom"
#define BROWSER_USER_AGENT_SAFARI  "safari"

/* Room enough for any string browser_user_agent_string or
 * browser_user_agent_app_name builds.                                       */
#define BROWSER_USER_AGENT_MAX 256

/*
 * browser_user_agents — the table, in the order Settings lists them: the
 * browser's own first, custom last.
 *
 * Inputs:
 *   count — out: how many
 *
 * Output:
 *   the table (static).
 */
const browser_user_agent *browser_user_agents(size_t *count);

/*
 * browser_user_agent_find — the identity with an id, or the browser's own
 * for an unknown or NULL id.
 *
 * Inputs:
 *   id — the id, may be NULL
 *
 * Output:
 *   an entry of the table, never NULL.
 */
const browser_user_agent *browser_user_agent_find(const char *id);

/*
 * browser_user_agent_string — the User-Agent string a setting means.
 *
 * Inputs:
 *   id             — the identity's id, may be NULL
 *   custom         — the custom string from Settings, may be NULL or empty
 *   safari_version — the installed Safari's version ("26.6.2"), not NULL
 *   out, out_len   — where Safari's string is built (BROWSER_USER_AGENT_MAX
 *                    bytes is enough)
 *
 * Output:
 *   the string to send (a table entry's, Safari's in out, or custom), or
 *   NULL when WebKit's own should go: the browser's own identity, or
 *   custom with nothing typed.
 */
const char *browser_user_agent_string(const char *id, const char *custom, const char *safari_version,
                                      char *out, size_t out_len);

/*
 * browser_user_agent_app_name — what follows WebKit's own part of the
 * User-Agent string for the browser's own identity: Safari's tokens with
 * the installed Safari's version, then this app's name.
 *
 * Inputs:
 *   safari_version — the installed Safari's version, not NULL
 *   out, out_len   — where it is written (BROWSER_USER_AGENT_MAX is enough)
 *
 * Output:
 *   out.
 */
const char *browser_user_agent_app_name(const char *safari_version, char *out, size_t out_len);

#endif /* BROWSER_USER_AGENT_H */
