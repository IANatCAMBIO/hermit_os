/*
 * plugins — Browser's extension point.  A plugin is a folder in the data
 * directory's plugins/ folder (browser_paths.h; Settings opens it) holding
 * a `plugin.ini` and what it names:
 *
 *   name        = Link Marker          the plugin's name (required)
 *   version     = 1.0
 *   description = one line for Settings
 *   match       = <pattern>            a URL pattern: a URL in which a star
 *                                       stands for any run of characters, e.g.
 *                                       the scheme, "://", a star, ".example.com/"
 *                                       and a star (url_input.h, browser_glob_match);
 *                                       repeat the key for several; none = every page
 *   run_at      = document-end         or document-start (default: end)
 *   all_frames  = true                 run in frames too (default: the page)
 *   script      = content.js           JavaScript run in matching pages
 *   style       = style.css            CSS added to matching pages
 *   native      = libname.dylib        a native plugin (plugin_api.h)
 *
 * The script and style run in every tab through WebKit's user scripts
 * (WKUserScript): Browser wraps them in a check of the page's URL against
 * the patterns, so WebKit does the injection and nothing runs per page in
 * the app.  A native plugin is dlopen()ed once and its hooks are called
 * from the navigation delegate.  Which plugins are off is a shared setting
 * (BROWSER_SETTING_PLUGINS_OFF).  Main thread only.
 */

#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>

#include "store.h"

/* Posted on the main thread when the set of enabled plugins or their
 * scripts changed: every tab rebuilds its user scripts.                     */
extern NSNotificationName const browser_plugins_changed;

/* One plugin, as Settings shows it.                                         */
@interface browser_plugin : NSObject
@property (nonatomic, copy)   NSString *name;
@property (nonatomic, copy)   NSString *version;
@property (nonatomic, copy)   NSString *summary;      /* the description line */
@property (nonatomic, copy)   NSString *path;         /* its folder           */
@property (nonatomic, copy)   NSArray<NSString *> *matches;
@property (nonatomic, assign) BOOL      at_start;
@property (nonatomic, assign) BOOL      all_frames;
@property (nonatomic, copy)   NSString *script;       /* file contents or nil */
@property (nonatomic, copy)   NSString *style;        /* file contents or nil */
@property (nonatomic, copy)   NSString *native;       /* dylib path or nil    */
@property (nonatomic, assign) BOOL      enabled;
@property (nonatomic, copy)   NSString *status;       /* "on", "off", or a problem */
@end

@interface browser_plugins : NSObject

/*
 * init_with_store: — the plugin set over the app's store, loaded from the
 * plugins folder at once (native plugins started).
 *
 * Inputs:
 *   store — the app's store (outlives the plugins)
 *
 * Output:
 *   the set.
 */
- (instancetype)init_with_store:(browser_store *)store;

/* The plugins, by name.                                                     */
@property (nonatomic, readonly) NSArray<browser_plugin *> *plugins;

/* The plugins folder.                                                       */
@property (nonatomic, readonly) NSString *directory;

/*
 * reload — read the folder again: new plugins start, removed ones stop,
 * changed scripts take effect in the next page load.
 */
- (void)reload;

/*
 * set_plugin:enabled: — switch a plugin on or off (a native one is started
 * or stopped).
 *
 * Inputs:
 *   name — the plugin
 *   on   — YES to run it
 */
- (void)set_plugin:(NSString *)name enabled:(BOOL)on;

/*
 * user_scripts — the WKUserScripts of every enabled plugin with a script
 * or style, for a tab's content controller.
 *
 * Output:
 *   the scripts (may be empty).
 */
- (NSArray<WKUserScript *> *)user_scripts;

/*
 * navigate:main_frame:redirect: — ask every enabled native plugin about a
 * navigation (plugin_api.h navigate).  The first plugin that blocks or
 * redirects decides.
 *
 * Inputs:
 *   url        — the URL about to load
 *   main_frame — YES for the page itself
 *   redirect   — out: the URL to load instead, when redirected
 *
 * Output:
 *   a browser_plugin_verdict.
 */
- (int)navigate:(NSString *)url main_frame:(BOOL)main_frame redirect:(NSString **)redirect;

/*
 * page_loaded:title: — tell every enabled native plugin a page loaded.
 *
 * Inputs:
 *   url   — the page
 *   title — its title
 */
- (void)page_loaded:(NSString *)url title:(NSString *)title;

/*
 * shutdown — stop every native plugin (at quit).
 */
- (void)shutdown;

@end
