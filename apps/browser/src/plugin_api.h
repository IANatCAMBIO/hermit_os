/*
 * plugin_api.h — the C interface of a NATIVE Browser plugin: what a
 * plugin's dylib exports and what Browser hands it.  A plugin folder in
 * the plugins directory (plugins.h) names its dylib in plugin.ini
 * (`native = libname.dylib`); Browser dlopen()s it at launch, calls
 * browser_plugin_entry() for the table below, starts it, and calls its
 * hooks on the main thread for as long as the plugin is enabled.
 *
 * A plugin may also, or instead, ship JavaScript and CSS run in pages
 * (plugin.ini `script =`, `style =`): that needs no code here.
 *
 * Build a plugin with:
 *   clang -dynamiclib -o libname.dylib name.c -I <this directory>
 *
 * The ABI is versioned: a plugin whose table says another
 * BROWSER_PLUGIN_ABI_VERSION is not started, and Settings says so.
 */

#ifndef BROWSER_PLUGIN_API_H
#define BROWSER_PLUGIN_API_H

#include <stddef.h>

/* The version of this header.  Put it in browser_plugin_api.abi_version.  */
#define BROWSER_PLUGIN_ABI_VERSION 1

/* The exported symbol a plugin dylib provides.                             */
#define BROWSER_PLUGIN_ENTRY "browser_plugin_entry"

/* What a navigate hook answers.                                             */
enum browser_plugin_verdict {
    BROWSER_PLUGIN_ALLOW    = 0,   /* load it                                */
    BROWSER_PLUGIN_BLOCK    = 1,   /* do not load it                         */
    BROWSER_PLUGIN_REDIRECT = 2,   /* load the URL written to `redirect`     */
};

/* What Browser offers a plugin.  Valid for the plugin's whole life, but
 * its functions may be called only from inside one of the plugin's hooks,
 * on the thread the hook was called on (the main thread): a thread or
 * timer of the plugin's own calling them is undefined.                     */
typedef struct browser_plugin_host {
    int abi_version;                               /* BROWSER_PLUGIN_ABI_VERSION */

    /*
     * log — a line in Browser's log (the system log, and the terminal under
     * `make run`), prefixed with the plugin's name.
     *
     * Inputs:
     *   message — the line
     */
    void (*log)(const char *message);

    /*
     * setting — read one of the plugin's own settings, kept with Browser's
     * (shared_settings, key "browser_plugin.<plugin name>.<key>").
     *
     * Inputs:
     *   key  — the setting's name
     *   buf  — receives the value, NUL-terminated
     *   size — size of buf
     *
     * Output:
     *   1 when set (buf filled, truncated to size), 0 when unset.
     */
    int (*setting)(const char *key, char *buf, size_t size);

    /*
     * set_setting — write one of the plugin's own settings.
     *
     * Inputs:
     *   key   — the setting's name
     *   value — the value, or NULL to remove it
     */
    void (*set_setting)(const char *key, const char *value);
} browser_plugin_host;

/* What a plugin provides.  Every hook may be NULL.                          */
typedef struct browser_plugin_api {
    int abi_version;                               /* BROWSER_PLUGIN_ABI_VERSION */

    /*
     * start — the plugin is enabled: set up.
     *
     * Inputs:
     *   host  — Browser's side, valid until stop
     *   state — out: the plugin's own pointer, passed to every hook
     *
     * Output:
     *   0 to run, -1 to refuse (the plugin stays off; Settings says so).
     */
    int (*start)(const browser_plugin_host *host, void **state);

    /*
     * stop — the plugin is disabled or Browser quits: release everything.
     *
     * Inputs:
     *   state — the pointer start gave
     */
    void (*stop)(void *state);

    /*
     * navigate — a page or frame is about to load.  Called on the main
     * thread before WebKit starts the request; keep it quick.
     *
     * Inputs:
     *   state         — the plugin's pointer
     *   url           — the URL about to load
     *   main_frame    — 1 for the page itself, 0 for a frame in it
     *   redirect      — buffer for a URL to load instead
     *   redirect_size — its size
     *
     * Output:
     *   a browser_plugin_verdict.
     */
    int (*navigate)(void *state, const char *url, int main_frame, char *redirect, size_t redirect_size);

    /*
     * page_loaded — a page finished loading in some tab.
     *
     * Inputs:
     *   state — the plugin's pointer
     *   url   — the page
     *   title — its title ("" when none)
     */
    void (*page_loaded)(void *state, const char *url, const char *title);
} browser_plugin_api;

/*
 * browser_plugin_entry — the function a plugin dylib exports under
 * BROWSER_PLUGIN_ENTRY.
 *
 * Output:
 *   the plugin's table, valid for the life of the dylib.
 */
typedef const browser_plugin_api *(*browser_plugin_entry_fn)(void);

#endif /* BROWSER_PLUGIN_API_H */
