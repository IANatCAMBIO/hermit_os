/* ===========================================================================
 * identity.h — who this build is: the ONE place each name is spelled
 *
 * Browser is the Hermit OS web browser.  Renaming it is an edit to this file
 * and nothing else: the Makefile reads the bundle name, identifier and
 * data folder out of it (see `ident` there), and every module includes
 * it.  Keep each definition on one line in the form `#define NAME "value"`
 * — that is what the Makefile parses.
 * =========================================================================== */

#ifndef BROWSER_IDENTITY_H
#define BROWSER_IDENTITY_H

/* The name shown to the user: window titles, the menu, tool panels.      */
#define BROWSER_APP_NAME "Browser"

/* The bundle is <BROWSER_BUNDLE_NAME>.app and its executable is
 * Contents/MacOS/<BROWSER_BUNDLE_NAME>.                                     */
#define BROWSER_BUNDLE_NAME "Browser"

/* CFBundleIdentifier.                                                      */
#define BROWSER_BUNDLE_ID "io.camb.hermit.browser"

/* The folder under ~/Library/Application Support/Hermit OS that holds what
 * is not in the shared database: cached filter lists, compiled content
 * rules, plugins (browser_paths.h).                                        */
#define BROWSER_DATA_DIR_NAME "browser"

/* The Info.plist key the Makefile stamps with the build time (UTC, ISO
 * 8601), shown in the About panel.                                         */
#define BROWSER_BUILD_DATE_KEY "BrowserBuildDate"

/* The app's artwork under icons/: the Makefile packs it into the .icns
 * (Finder, the Dock) and ships it in Resources, where the Dock tile and the
 * About panel load it by this name.                                        */
#define BROWSER_APP_ICON "globe.png"

/* What follows WebKit's own part of the User-Agent string while Settings
 * leaves the identity as the browser's own (user_agent.h): the Safari
 * tokens sites look for, then this app's name.                              */
#define BROWSER_USER_AGENT_NAME "Version/17.4 Safari/605.1.15 Browser/1.0"

#endif /* BROWSER_IDENTITY_H */
