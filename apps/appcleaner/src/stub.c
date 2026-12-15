#include "stub.h"
#include "apps.h"

#include <mach-o/dyld.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

/*
 * find_block_png — locate block.png in the same directory as the running
 * binary (works in-tree and after make install).
 *
 * Output: 1 if found and path written to out, 0 otherwise.
 */
static int
find_block_png(char *out, size_t out_len)
{
    char exe[APP_MAX_PATH];
    uint32_t sz = (uint32_t)sizeof(exe);
    if (_NSGetExecutablePath(exe, &sz) != 0)
        return 0;

    char *slash = strrchr(exe, '/');
    if (!slash)
        return 0;
    slash[1] = '\0';

    snprintf(out, out_len, "%sblock.png", exe);

    struct stat st;
    return stat(out, &st) == 0;
}

/*
 * make_icns — convert a PNG to an .icns file using sips and iconutil.
 *
 * Inputs:  png_path — source PNG
 *          out_icns — destination .icns path
 * Output:  1 on success, 0 on failure.
 */
static int
make_icns(const char *png_path, const char *out_icns)
{
    char tmpdir[] = "/tmp/appcleaner_iconset_XXXXXX";
    if (mkdtemp(tmpdir) == NULL)
        return 0;

    char iconset[APP_MAX_PATH];
    snprintf(iconset, sizeof(iconset), "%s/AppIcon.iconset", tmpdir);
    mkdir(iconset, 0755);

    static const struct { int size; const char *name; } sizes[] = {
        {   16, "icon_16x16"      },
        {   32, "icon_16x16@2x"  },
        {   32, "icon_32x32"      },
        {   64, "icon_32x32@2x"  },
        {  128, "icon_128x128"    },
        {  256, "icon_128x128@2x" },
        {  256, "icon_256x256"    },
        {  512, "icon_256x256@2x" },
        {  512, "icon_512x512"    },
        { 1024, "icon_512x512@2x" },
    };

    char cmd[APP_MAX_PATH * 2 + 128];
    for (int i = 0; i < (int)(sizeof(sizes) / sizeof(sizes[0])); i++) {
        snprintf(cmd, sizeof(cmd),
                 "sips -z %d %d \"%s\" --out \"%s/%s.png\" >/dev/null 2>&1",
                 sizes[i].size, sizes[i].size,
                 png_path, iconset, sizes[i].name);
        system(cmd);
    }

    snprintf(cmd, sizeof(cmd),
             "iconutil -c icns \"%s\" -o \"%s\" 2>/dev/null",
             iconset, out_icns);
    int ok = system(cmd) == 0;

    snprintf(cmd, sizeof(cmd), "rm -rf \"%s\"", tmpdir);
    system(cmd);

    return ok;
}

int
stub_plist_read_key(const char *plist_path, const char *key,
                    char *out, size_t out_len)
{
    char cmd[APP_MAX_PATH + 128];
    snprintf(cmd, sizeof(cmd),
             "plutil -extract %s raw -o - \"%s\" 2>/dev/null",
             key, plist_path);

    FILE *fp = popen(cmd, "r");
    if (!fp)
        return 0;

    int found = 0;
    if (fgets(out, (int)out_len, fp)) {
        size_t len = strlen(out);
        while (len > 0 &&
               (out[len - 1] == '\n' || out[len - 1] == '\r'))
            out[--len] = '\0';
        found = len > 0;
    }
    pclose(fp);
    return found;
}

int
stub_create(const char *app_path, const char *app_name,
            const char *bundle_id, const char *version)
{
    char contents[APP_MAX_PATH], macos[APP_MAX_PATH], resources[APP_MAX_PATH];
    snprintf(contents,  sizeof(contents),  "%s/Contents",            app_path);
    snprintf(macos,     sizeof(macos),     "%s/Contents/MacOS",      app_path);
    snprintf(resources, sizeof(resources), "%s/Contents/Resources",  app_path);

    if (mkdir(app_path,   0755) != 0 ||
        mkdir(contents,   0755) != 0 ||
        mkdir(macos,      0755) != 0 ||
        mkdir(resources,  0755) != 0) {
        fprintf(stderr, "stub: failed to create directory structure\n");
        return -1;
    }

    /* Marker file — used by apps_discover to exclude stubs from normal listings. */
    char path[APP_MAX_PATH];
    snprintf(path, sizeof(path), "%s/Contents/.appcleaner_stub", app_path);
    FILE *f = fopen(path, "w");
    if (f) fclose(f);

    /* PkgInfo */
    snprintf(path, sizeof(path), "%s/Contents/PkgInfo", app_path);
    f = fopen(path, "w");
    if (f) { fprintf(f, "APPL????"); fclose(f); }

    /* Info.plist — no CFBundleDocumentTypes, no CFBundleURLTypes,
       LSBackgroundOnly so it never shows in the Dock or menu bar */
    snprintf(path, sizeof(path), "%s/Contents/Info.plist", app_path);
    f = fopen(path, "w");
    if (!f) {
        fprintf(stderr, "stub: failed to write Info.plist\n");
        return -1;
    }
    fprintf(f,
        "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        "<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\""
        " \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n"
        "<plist version=\"1.0\">\n"
        "<dict>\n"
        "\t<key>CFBundleExecutable</key>\n"
        "\t<string>stub</string>\n"
        "\t<key>CFBundleIdentifier</key>\n"
        "\t<string>%s</string>\n"
        "\t<key>CFBundleName</key>\n"
        "\t<string>%s</string>\n"
        "\t<key>CFBundleDisplayName</key>\n"
        "\t<string>%s</string>\n"
        "\t<key>CFBundleVersion</key>\n"
        "\t<string>%s</string>\n"
        "\t<key>CFBundlePackageType</key>\n"
        "\t<string>APPL</string>\n"
        "\t<key>CFBundleIconFile</key>\n"
        "\t<string>AppIcon</string>\n"
        "\t<key>LSUIElement</key>\n"
        "\t<true/>\n"
        "\t<key>LSBackgroundOnly</key>\n"
        "\t<true/>\n"
        "</dict>\n"
        "</plist>\n",
        bundle_id, app_name, app_name, version);
    fclose(f);

    /* Executable — empty shell script, exits immediately */
    snprintf(path, sizeof(path), "%s/Contents/MacOS/stub", app_path);
    f = fopen(path, "w");
    if (!f) {
        fprintf(stderr, "stub: failed to write executable\n");
        return -1;
    }
    fprintf(f, "#!/bin/sh\n");
    fclose(f);
    chmod(path, 0755);

    /* Icon */
    char png[APP_MAX_PATH];
    if (find_block_png(png, sizeof(png))) {
        char icns[APP_MAX_PATH];
        snprintf(icns, sizeof(icns),
                 "%s/Contents/Resources/AppIcon.icns", app_path);
        if (!make_icns(png, icns))
            fprintf(stderr,
                    "stub: icon conversion failed, stub will use default icon\n");
    } else {
        fprintf(stderr,
                "stub: block.png not found next to binary, "
                "stub will use default icon\n");
    }

    printf("Stub placed at %s\n", app_path);
    return 0;
}
