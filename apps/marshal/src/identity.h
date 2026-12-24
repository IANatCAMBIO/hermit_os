/*
 * identity.h — Marshal's names, spelled once for the app, its extension and
 * the Makefile, which reads them from here.
 */
#ifndef MARSHAL_IDENTITY_H
#define MARSHAL_IDENTITY_H

/* The name shown to the user: menus, windows, the About panel. */
#define MARSHAL_APP_NAME "Marshal"

/* The bundle is <MARSHAL_BUNDLE_NAME>.app, and so is its executable. */
#define MARSHAL_BUNDLE_NAME "Marshal"

/* CFBundleIdentifier.  It is also the app group and the start of the
 * extension's mach service name, which macOS requires to match. */
#define MARSHAL_BUNDLE_ID "io.camb.hermit.marshal"

/* The network extension's bundle identifier; its bundle and its executable
 * are named for it, as macOS requires. */
#define MARSHAL_EXTENSION_ID "io.camb.hermit.marshal.extension"

/* Where the extension, which runs as root, keeps the rules, the settings and
 * the profiles. */
#define MARSHAL_DATA_DIR "/Library/Application Support/Hermit OS/Marshal"

#endif /* MARSHAL_IDENTITY_H */
