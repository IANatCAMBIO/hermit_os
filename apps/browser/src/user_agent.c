/*
 * user_agent — see user_agent.h.
 */

#include "user_agent.h"
#include "identity.h"

#include <stdio.h>
#include <string.h>

/* Safari's own tokens, "%s" its version: the tail of Safari's string and
 * of the browser's own (browser_user_agent_app_name).                       */
#define SAFARI_TOKENS "Version/%s Safari/605.1.15"

/* WebKit's part of Safari's string on a Mac (frozen by WebKit).             */
#define SAFARI_PREFIX "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) "

/* The strings the mainstream browsers sent on a Mac at the end of 2026.
 * Chrome and Edge froze everything but the major version years ago; a
 * site reads the browser name, not the number, so these age gracefully. */
static const browser_user_agent agents[] = {
    { BROWSER_USER_AGENT_DEFAULT, "Browser (this app)", NULL },
    { BROWSER_USER_AGENT_SAFARI, "Safari", NULL },
    { "chrome",  "Chrome",
      "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) "
      "Chrome/158.0.0.0 Safari/537.36" },
    { "firefox", "Firefox",
      "Mozilla/5.0 (Macintosh; Intel Mac OS X 10.15; rv:159.0) Gecko/20100101 Firefox/159.0" },
    { "edge",    "Edge",
      "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) "
      "Chrome/158.0.0.0 Safari/537.36 Edg/158.0.0.0" },
    { BROWSER_USER_AGENT_CUSTOM, "Custom…", NULL },
};
#define AGENT_COUNT (sizeof agents / sizeof agents[0])

/* browser_user_agents — see user_agent.h.                                  */
const browser_user_agent *
browser_user_agents(size_t *count)
{
    *count = AGENT_COUNT;
    return agents;
}

/* browser_user_agent_find — see user_agent.h.                              */
const browser_user_agent *
browser_user_agent_find(const char *id)
{
    if (id != NULL) {
        for (size_t i = 0; i < AGENT_COUNT; i++) {
            if (strcmp(agents[i].id, id) == 0) {
                return &agents[i];
            }
        }
    }
    return &agents[0];
}

/* browser_user_agent_string — see user_agent.h.                            */
const char *
browser_user_agent_string(const char *id, const char *custom, const char *safari_version, char *out, size_t out_len)
{
    const browser_user_agent *agent = browser_user_agent_find(id);
    if (strcmp(agent->id, BROWSER_USER_AGENT_CUSTOM) == 0) {
        return custom != NULL && custom[0] != '\0' ? custom : NULL;
    }
    if (strcmp(agent->id, BROWSER_USER_AGENT_SAFARI) == 0) {
        snprintf(out, out_len, SAFARI_PREFIX SAFARI_TOKENS, safari_version);
        return out;
    }
    return agent->string;
}

/* browser_user_agent_app_name — see user_agent.h.                          */
const char *
browser_user_agent_app_name(const char *safari_version, char *out, size_t out_len)
{
    snprintf(out, out_len, SAFARI_TOKENS " " BROWSER_USER_AGENT_APP_TOKEN, safari_version);
    return out;
}
