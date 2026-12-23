/*
 * stub_test — checks for the stub placeholder: the identity it reads from
 * an app, the bundle it builds, and that it is told from an app.
 *
 * Everything is built in a scratch directory; no real app is read or
 * replaced.  The icon test runs sips and iconutil on the shipped
 * resources/stub_icon.png, so run it from the app folder (make test-unit).
 */

#include "test_check.h"
#include "clean.h"
#include "stub.h"
#include "util.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

/*
 * exists — whether a path exists.
 *
 * Inputs:
 *   dir  — directory
 *   leaf — path inside it
 * Output:
 *   1 if dir/leaf exists, 0 otherwise.
 */
static int
exists(const char *dir, const char *leaf)
{
    char path[APP_MAX_PATH];
    struct stat st;

    snprintf(path, sizeof(path), "%s/%s", dir, leaf);
    return stat(path, &st) == 0;
}

/*
 * write_plist — give a fake app an Info.plist with a bundle ID and version.
 *
 * Inputs:
 *   app — the fake .app folder, which must exist
 * Output:
 *   none; a failure surfaces as a missed check.
 */
static void
write_plist(const char *app)
{
    char path[APP_MAX_PATH];
    FILE *f;

    snprintf(path, sizeof(path), "%s/Contents", app);
    mkdir(path, 0755);
    snprintf(path, sizeof(path), "%s/Contents/Info.plist", app);
    f = fopen(path, "w");
    if (f == NULL)
        return;
    fprintf(f, "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
               "<plist version=\"1.0\"><dict>\n"
               "<key>CFBundleIdentifier</key><string>com.example.sample</string>\n"
               "<key>CFBundleVersion</key><string>42</string>\n"
               "</dict></plist>\n");
    fclose(f);
}

/*
 * test_identity — a present app gives its plist's ID and version; a missing
 * one gives the derived fallbacks.
 *
 * Inputs:
 *   dir — the scratch directory
 */
static void
test_identity(const char *dir)
{
    char app[APP_MAX_PATH];
    stub_identity_t id;

    snprintf(app, sizeof(app), "%s/Sample App.app", dir);
    mkdir(app, 0755);
    write_plist(app);
    stub_identity_read(app, &id);
    check(strcmp(id.name, "Sample App") == 0, "identity: name is the path without .app");
    check(strcmp(id.bundle_id, "com.example.sample") == 0, "identity: bundle ID from the plist");
    check(strcmp(id.version, "42") == 0, "identity: version from the plist");

    snprintf(app, sizeof(app), "%s/Gone Away.app", dir);
    stub_identity_read(app, &id);
    check(strcmp(id.name, "Gone Away") == 0, "identity: name of a missing app");
    check(strcmp(id.bundle_id, "com.appcleaner.stub.gone-away") == 0,
          "identity: derived bundle ID, lowercased with dashes");
    check(strcmp(id.version, "1") == 0, "identity: version defaults to 1");
}

/*
 * test_names_are_not_commands — names holding shell syntax stay names, in
 * every tool the module runs.
 *
 * Inputs:
 *   dir — the scratch directory
 */
static void
test_names_are_not_commands(const char *dir)
{
    char app[APP_MAX_PATH];
    char planted[APP_MAX_PATH];
    char out[8];
    stub_identity_t id;

    snprintf(app, sizeof(app), "%s/X$(touch $TMPDIR_PLANT)`touch $TMPDIR_PLANT`.app", dir);
    snprintf(planted, sizeof(planted), "%s/planted", dir);
    setenv("TMPDIR_PLANT", planted, 1);

    stub_identity_read(app, &id);
    check(stub_create(app, &id, "resources/stub_icon.png") == 0, "names: a stub under a hostile name");
    check(exists(app, "Contents/Resources/AppIcon.icns"), "names: ... with its icon");
    stub_identity_read(app, &id);
    app_info_t *found = app_find_direct("X$(touch $TMPDIR_PLANT)", 0);
    free(found);
    check(!exists(dir, "planted"), "names: nothing in a name was run");
    check(remove_recursive(app) == 0 && access(app, F_OK) != 0, "names: ... and it is removed");

    check(run_tool((const char *[]){ "echo", "a b  c$HOME", NULL }, out, sizeof(out)) == 1
          && strcmp(out, "a b  c$") == 0, "run_tool: arguments untouched, output cut to fit");
    check(run_tool((const char *[]){ "false", NULL }, NULL, 0) == 0, "run_tool: a failure is told");
    check(run_tool((const char *[]){ "no-such-tool-here", NULL }, out, sizeof(out)) == 0 && out[0] == '\0',
          "run_tool: so is a tool that is missing");
}

/*
 * test_create — build a stub without an icon and one with the shipped icon,
 * check what each bundle holds, and that a taken path is refused.
 *
 * Inputs:
 *   dir — the scratch directory
 */
static void
test_create(const char *dir)
{
    char app[APP_MAX_PATH];
    char plain[APP_MAX_PATH];
    stub_identity_t id;

    snprintf(plain, sizeof(plain), "%s/Plain.app", dir);
    stub_identity_read(plain, &id);
    check(stub_create(plain, &id, NULL) == 0, "create: stub without an icon");
    check(app_is_stub(plain), "create: marked as a stub");
    check(exists(plain, "Contents/Info.plist"), "create: Info.plist");
    snprintf(app, sizeof(app), "%s/Contents/MacOS/stub", plain);
    check(access(app, X_OK) == 0, "create: executable stub");
    check(!exists(plain, "Contents/Resources/AppIcon.icns"), "create: no icon when none is given");
    check(stub_create(plain, &id, NULL) != 0, "create: a taken path is refused");

    snprintf(app, sizeof(app), "%s/Sample App.app", dir);
    check(!app_is_stub(app), "create: an app is not a stub");

    snprintf(app, sizeof(app), "%s/Iconic.app", dir);
    stub_identity_read(app, &id);
    check(stub_create(app, &id, "resources/stub_icon.png") == 0, "create: stub with the shipped icon");
    check(exists(app, "Contents/Resources/AppIcon.icns"), "create: icon converted");
}

/*
 * main — run every check over a scratch directory, then remove it.
 *
 * Output:
 *   0 if every check passed, 1 otherwise.
 */
int
main(void)
{
    char dir[] = "/tmp/appcleaner_stub_test.XXXXXX";

    if (mkdtemp(dir) == NULL) {
        printf("could not make a scratch directory\n");
        return 1;
    }
    test_identity(dir);
    test_create(dir);
    test_names_are_not_commands(dir);

    /* The scratch tree is this test's own and holds nothing else. */
    if (remove_recursive(dir) != 0)
        printf("  note: could not remove %s\n", dir);
    return check_result();
}
