/*
 * identity.h — Drives' names, spelled once for the code and the Makefile,
 * which reads them from here.
 */
#ifndef DRIVES_IDENTITY_H
#define DRIVES_IDENTITY_H

/* The name shown to the user: menus, the window's title, the About panel.
 * macOS puts it in front of a mount's folder too: Drives-MyDrive. */
#define DRIVES_APP_NAME "Drives"

/* The bundle is <DRIVES_BUNDLE_NAME>.app, and so is its executable. */
#define DRIVES_BUNDLE_NAME "Drives"

/* CFBundleIdentifier. */
#define DRIVES_BUNDLE_ID "io.camb.hermit.drives"

/* The File Provider extension inside the app: its identifier, which has to
 * begin with the app's, and its bundle's and executable's name. */
#define DRIVES_EXTENSION_ID "io.camb.hermit.drives.provider"
#define DRIVES_EXTENSION_NAME "drives_provider"

/* The Keychain item that holds the Google client and sign-in. */
#define DRIVES_KEYCHAIN_SERVICE "io.camb.hermit.drives.google"

/* Its folder under ~/Library/Application Support/Hermit OS. */
#define DRIVES_DATA_DIR_NAME "drives"

#endif /* DRIVES_IDENTITY_H */
