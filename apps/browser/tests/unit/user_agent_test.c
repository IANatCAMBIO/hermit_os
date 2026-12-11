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
    check(count == 6, "agents: the browser, Safari, Chrome, Firefox, Edge and custom");
    check_str(agents[0].id, BROWSER_USER_AGENT_DEFAULT, "agents: the browser's own first");
    check_str(agents[count - 1].id, BROWSER_USER_AGENT_CUSTOM, "agents: custom last");
    check_str(agents[1].id, BROWSER_USER_AGENT_SAFARI, "agents: Safari second");
    check(agents[0].string == NULL && agents[1].string == NULL && agents[count - 1].string == NULL,
          "agents: the browser's, Safari's and custom carry no string of their own");
    for (size_t i = 2; i < count - 1; i++) {
        check(agents[i].string != NULL && strncmp(agents[i].string, "Mozilla/5.0 (Macintosh;", 23) == 0, "agents: a Mac string for each named browser");
    }

    check(browser_user_agent_find(NULL) == &agents[0], "find: NULL is the browser's own");
    check(browser_user_agent_find("netscape") == &agents[0], "find: so is an unknown id");
    check_str(browser_user_agent_find("firefox")->name, "Firefox", "find: by id");

    char buf[BROWSER_USER_AGENT_MAX];
#define UA(id, custom) browser_user_agent_string((id), (custom), "26.6.2", buf, sizeof buf)
    check(UA(NULL, NULL) == NULL, "string: the browser's own sends WebKit's");
    check(UA("browser", "ignored") == NULL, "string: ... whatever custom holds");
    check_str(UA("safari", NULL),
              "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) "
              "Version/26.6.2 Safari/605.1.15", "string: Safari's carries the version given");
    check(strstr(UA("chrome", NULL), "Chrome/") != NULL
          && strstr(UA("chrome", NULL), "Edg/") == NULL, "string: Chrome's names Chrome, not Edge");
    check(strstr(UA("edge", NULL), "Edg/") != NULL, "string: Edge's carries the Edg token");
    check(strstr(UA("firefox", NULL), "Gecko/") != NULL, "string: Firefox's is a Gecko string");
    check_str(UA("custom", "MyAgent/1.0"), "MyAgent/1.0", "string: custom sends what was typed");
    check(UA("custom", "") == NULL && UA("custom", NULL) == NULL, "string: custom with nothing typed sends WebKit's");
#undef UA

    check_str(browser_user_agent_app_name("26.6.2", buf, sizeof buf), "Version/26.6.2 Safari/605.1.15 Browser/1.0",
              "app name: Safari's tokens with the version, then the app's");
    return check_result();
}
