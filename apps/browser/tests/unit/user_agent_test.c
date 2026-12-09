/*
 * user_agent_test — the identities Settings offers and the string each
 * setting sends.
 */

#include "check.h"
#include "user_agent.h"

#include <string.h>

int
main(void)
{
    size_t count = 0;
    const browser_user_agent *agents = browser_user_agents(&count);
    check(count == 5, "agents: the browser, Chrome, Firefox, Edge and custom");
    check_str(agents[0].id, BROWSER_USER_AGENT_DEFAULT, "agents: the browser's own first");
    check_str(agents[count - 1].id, BROWSER_USER_AGENT_CUSTOM, "agents: custom last");
    check(agents[0].string == NULL && agents[count - 1].string == NULL, "agents: those two carry no string of their own");
    for (size_t i = 1; i < count - 1; i++) {
        check(agents[i].string != NULL && strncmp(agents[i].string, "Mozilla/5.0 (Macintosh;", 23) == 0, "agents: a Mac string for each named browser");
    }

    check(browser_user_agent_find(NULL) == &agents[0], "find: NULL is the browser's own");
    check(browser_user_agent_find("netscape") == &agents[0], "find: so is an unknown id");
    check_str(browser_user_agent_find("firefox")->name, "Firefox", "find: by id");

    check(browser_user_agent_string(NULL, NULL) == NULL, "string: the browser's own sends WebKit's");
    check(browser_user_agent_string("browser", "ignored") == NULL, "string: ... whatever custom holds");
    check(strstr(browser_user_agent_string("chrome", NULL), "Chrome/") != NULL
          && strstr(browser_user_agent_string("chrome", NULL), "Edg/") == NULL, "string: Chrome's names Chrome, not Edge");
    check(strstr(browser_user_agent_string("edge", NULL), "Edg/") != NULL, "string: Edge's carries the Edg token");
    check(strstr(browser_user_agent_string("firefox", NULL), "Gecko/") != NULL, "string: Firefox's is a Gecko string");
    check_str(browser_user_agent_string("custom", "MyAgent/1.0"), "MyAgent/1.0", "string: custom sends what was typed");
    check(browser_user_agent_string("custom", "") == NULL && browser_user_agent_string("custom", NULL) == NULL,
          "string: custom with nothing typed sends WebKit's");
    return check_result();
}
