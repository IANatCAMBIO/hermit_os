#ifndef STUB_H
#define STUB_H

#include "apps.h"

/*
 * stub_identity_t — what a stub calls itself: the name, bundle ID and version
 * of the app it stands in for.
 */
typedef struct {
    char name[APP_MAX_NAME];
    char bundle_id[APP_MAX_BUNDLE];
    char version[APP_MAX_VERSION];
} stub_identity_t;

/*
 * stub_identity_read — work out a stub's identity from the app at app_path.
 * Read it before the app is removed: the bundle ID and version come from its
 * Info.plist while it is still there.
 *
 * Inputs:
 *   app_path — the app's .app path; it need not exist
 *   out      — filled in, must not be NULL
 *
 * Output:
 *   None. The name is the path's last component without ".app"; a bundle ID
 *   the plist does not give is "com.appcleaner.stub.<name>" (lowercased,
 *   spaces as dashes), a version it does not give is "1".
 */
void stub_identity_read(const char *app_path, stub_identity_t *out);

/*
 * stub_create — build a minimal inert .app placeholder at app_path.
 *
 * The stub occupies the original install path so policy agents see something
 * there and do not re-install the real app.  It registers no file types, no
 * URL schemes, runs as background-only, and its executable is an empty shell
 * script that exits immediately.  It carries a marker file that
 * apps_discover() uses to tell stubs from apps.
 *
 * Inputs:
 *   app_path — destination path, e.g. /Applications/Foo.app (must not exist)
 *   identity — what the stub calls itself (stub_identity_read())
 *   icon_png — the picture to turn into the stub's icon, or NULL for the
 *              default app icon; one that is missing or fails to convert
 *              also leaves the default, with a message on stderr
 *
 * Output: 0 on success, -1 on failure (with a message on stderr).
 */
int stub_create(const char *app_path, const stub_identity_t *identity, const char *icon_png);

#endif /* STUB_H */
