/* ===========================================================================
 * identity.h — who this build is: the ONE place each name is spelled
 *
 * Hermit OS Database Manager is the menu bar app that creates and looks after the
 * SQLite file Notes and Tasks share, and looks after the Vault database.  Renaming it is an edit to this file
 * and nothing else: the Makefile reads the bundle name, identifier and
 * icon out of it (see `ident` there), and every module includes it.  Keep
 * each definition on one line in the form `#define NAME "value"` — that is
 * what the Makefile parses.
 * =========================================================================== */

#ifndef CDB_IDENTITY_H
#define CDB_IDENTITY_H

/* The name shown to the user: the window title, the menu, tool panels. */
#define CDB_APP_NAME "Hermit OS Database Manager"

/* The bundle is <CDB_BUNDLE_NAME>.app and its executable is
 * Contents/MacOS/<CDB_BUNDLE_NAME>.                                         */
#define CDB_BUNDLE_NAME "hermit_db"

/* CFBundleIdentifier; also the login item's identity (SMAppService).       */
#define CDB_BUNDLE_ID "io.camb.hermit.db"

/* The app's icon, resources/app_icon.png: the lantern and its glow.  Finder
 * gets it as an .icns through CFBundleIconFile (the Makefile builds that
 * from the PNG); the About panel loads the PNG by this name
 * (shared_ui_app_icon).                                                     */
#define CDB_APP_ICON "app_icon.png"

/* The menu bar item's artwork, resources/menu_bar_icon.png: the lantern
 * without its glow, filling the image, so it is legible at that size.       */
#define CDB_MENU_BAR_ICON "menu_bar_icon.png"

/* The lock that keeps the daemon to one copy per database: a file in the
 * run folder beside the database, held with flock() for the life of the process.             */
#define CDB_LOCK_FILENAME "hermit_db.lock"

/* Vault's CFBundleIdentifier: its preferences say which database it opened
 * last, where the panel that chooses one starts.                            */
#define CDB_VAULT_BUNDLE_ID "io.camb.hermit.vault"

/* The Info.plist key the Makefile stamps with the build time (UTC, ISO
 * 8601), shown in the About panel.                                          */
#define CDB_BUILD_DATE_KEY "HermitDbBuildDate"

#endif /* CDB_IDENTITY_H */
