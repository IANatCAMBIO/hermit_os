/*
 * identity.h — Shepherd's names, spelled once for the code and the Makefile,
 * which reads them from here.
 */
#ifndef SHEPHERD_IDENTITY_H
#define SHEPHERD_IDENTITY_H

/* The name shown to the user: menus, the window's title, the About panel. */
#define SHEPHERD_APP_NAME "Shepherd"

/* The bundle is <SHEPHERD_BUNDLE_NAME>.app, and so is its executable. */
#define SHEPHERD_BUNDLE_NAME "Shepherd"

/* CFBundleIdentifier. */
#define SHEPHERD_BUNDLE_ID "io.camb.hermit.shepherd"

/* Its folder under ~/Library/Application Support/Hermit OS. */
#define SHEPHERD_DATA_DIR_NAME "shepherd"

#endif /* SHEPHERD_IDENTITY_H */
