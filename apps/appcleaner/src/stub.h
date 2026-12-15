#ifndef STUB_H
#define STUB_H

#include <stddef.h>

/*
 * stub_create — build a minimal inert .app placeholder at app_path.
 *
 * The stub occupies the original install path so policy agents see something
 * there and do not re-install the real app.  It registers no file types, no
 * URL schemes, runs as background-only, and its executable is an empty shell
 * script that exits immediately.
 *
 * Inputs:
 *   app_path  — destination path, e.g. /Applications/Foo.app (must not exist)
 *   app_name  — display name, e.g. "Foo"
 *   bundle_id — original bundle ID; used to form the stub's own ID
 *
 * Output: 0 on success, -1 on failure.
 */
/*
 * stub_plist_read_key — extract a string value from an Info.plist using
 * plutil, which handles both XML and binary plist formats.
 *
 * Inputs:  plist_path — path to the .plist file
 *          key        — top-level key name (e.g. "CFBundleIdentifier")
 *          out/out_len — output buffer
 * Output:  1 on success, 0 if not found or plutil unavailable.
 */
int stub_plist_read_key(const char *plist_path, const char *key,
                        char *out, size_t out_len);

int stub_create(const char *app_path, const char *app_name,
                const char *bundle_id, const char *version);

#endif /* STUB_H */
