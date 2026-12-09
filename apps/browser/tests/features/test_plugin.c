/*
 * test_plugin — a native plugin for the plugin feature test, written as a
 * plugin author would write one against plugin_api.h: it blocks every
 * navigation to blocked.example, redirects redirect.example to
 * target.example, and counts the pages it is told about in one of its
 * settings ("pages"), which the test reads back.
 */

#include "plugin_api.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* The plugin's state: the host, and the pages seen.                        */
typedef struct {
    const browser_plugin_host *host;
    int                        pages;
} state_t;

/*
 * start — plugin_api.h start.
 */
static int
start(const browser_plugin_host *host, void **state)
{
    state_t *s = calloc(1, sizeof *s);
    if (s == NULL) {
        return -1;
    }
    s->host = host;
    host->log("test plugin started");
    *state = s;
    return 0;
}

/*
 * stop — plugin_api.h stop.
 */
static void
stop(void *state)
{
    free(state);
}

/*
 * navigate — plugin_api.h navigate.
 */
static int
navigate(void *state, const char *url, int main_frame, char *redirect, size_t redirect_size)
{
    (void)state;
    (void)main_frame;
    if (strstr(url, "blocked.example") != NULL) {
        return BROWSER_PLUGIN_BLOCK;
    }
    if (strstr(url, "redirect.example") != NULL) {
        snprintf(redirect, redirect_size, "https://target.example/");
        return BROWSER_PLUGIN_REDIRECT;
    }
    return BROWSER_PLUGIN_ALLOW;
}

/*
 * page_loaded — plugin_api.h page_loaded: count, and keep the count.
 */
static void
page_loaded(void *state, const char *url, const char *title)
{
    (void)url;
    (void)title;
    state_t *s = state;
    char value[32];
    snprintf(value, sizeof value, "%d", ++s->pages);
    s->host->set_setting("pages", value);
}

static const browser_plugin_api api = {
    .abi_version = BROWSER_PLUGIN_ABI_VERSION,
    .start       = start,
    .stop        = stop,
    .navigate    = navigate,
    .page_loaded = page_loaded,
};

/*
 * browser_plugin_entry — plugin_api.h BROWSER_PLUGIN_ENTRY.
 */
const browser_plugin_api *
browser_plugin_entry(void)
{
    return &api;
}
