/*
 * identity.h — Sparrow's names, spelled once for the app, its extension and
 * the Makefile, which reads them from here.
 */
#ifndef SPARROW_IDENTITY_H
#define SPARROW_IDENTITY_H

/* The name shown to the user: menus, windows, the About panel. */
#define SPARROW_APP_NAME "Sparrow"

/* The bundle is <SPARROW_BUNDLE_NAME>.app, and so is its executable. */
#define SPARROW_BUNDLE_NAME "Sparrow"

/* CFBundleIdentifier.  It is also the app group and the start of the
 * extension's mach service name, which macOS requires to match. */
#define SPARROW_BUNDLE_ID "io.camb.hermit.sparrow"

/* The network extension's bundle identifier; its bundle and its executable
 * are named for it, as macOS requires. */
#define SPARROW_EXTENSION_ID "io.camb.hermit.sparrow.extension"

/* Where the extension, which runs as root, keeps the rules, the settings and
 * the profiles. */
#define SPARROW_DATA_DIR "/Library/Application Support/Hermit OS/Sparrow"

#endif /* SPARROW_IDENTITY_H */
