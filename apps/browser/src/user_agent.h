/*
 * user_agent — the identities the browser can present to sites.  Some
 * sites refuse or cut down a browser they do not recognise, so Settings
 * lets the user appear as Chrome, Firefox or Edge, or send a string of
 * their own.
 *
 * Plain C, no allocation: the table is static and the strings it points
 * at live as long as the program.
 */

#ifndef BROWSER_USER_AGENT_H
#define BROWSER_USER_AGENT_H

#include <stddef.h>

/* One identity: its id (the BROWSER_SETTING_USER_AGENT value), its name
 * as Settings shows it, and the User-Agent string sent — NULL for the
 * browser's own (WebKit's, with BROWSER_USER_AGENT_NAME appended) and for
 * the custom entry, whose string is the user's. */
typedef struct {
    const char *id;
    const char *name;
    const char *string;
} browser_user_agent;

#define BROWSER_USER_AGENT_DEFAULT "browser"
#define BROWSER_USER_AGENT_CUSTOM  "custom"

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
 *   id     — the identity's id, may be NULL
 *   custom — the custom string from Settings, may be NULL or empty
 *
 * Output:
 *   the string to send (a table entry's, or custom), or NULL when WebKit's
 *   own should go: the browser's own identity, or custom with nothing
 *   typed.
 */
const char *browser_user_agent_string(const char *id, const char *custom);

#endif /* BROWSER_USER_AGENT_H */
