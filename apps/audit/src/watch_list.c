/*
 * watch_list.c — what Audit looks after.
 */
#include "watch_list.h"

#include "identity.h"

#include <dirent.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

/* An entry before the home folders are filled in. */
typedef struct {
    const char *path;       /* one that does not start with / is in each home folder */
    watch_kind kind;
} entry_t;

static const entry_t entries[] = {
    /* The tweak loader: what is here runs inside other apps. */
    { "/private/var/ammonia", watch_tree },
    { "/Library/Preferences/com.apple.security.libraryvalidation.plist", watch_file },
    /* What starts by itself. */
    { "/Library/LaunchDaemons", watch_tree },
    { "/Library/LaunchAgents", watch_tree },
    { "/Library/PrivilegedHelperTools", watch_tree },
    { "/Library/Security/SecurityAgentPlugins", watch_tree },
    { "/private/var/at/tabs", watch_tree },
    { "Library/LaunchAgents", watch_tree },
    /* Who may become root or sign in, and what every shell runs. */
    { "/private/etc/sudoers", watch_file },
    { "/private/etc/sudoers.d", watch_tree },
    { "/private/etc/pam.d", watch_tree },
    { "/private/etc/ssh", watch_tree },
    { "/private/etc/hosts", watch_file },
    { "/private/etc/synthetic.conf", watch_file },
    { "/private/etc/profile", watch_file },
    { "/private/etc/bashrc", watch_file },
    { "/private/etc/zshenv", watch_file },
    { "/private/etc/zprofile", watch_file },
    { "/private/etc/zshrc", watch_file },
    { ".profile", watch_file },
    { ".bash_profile", watch_file },
    { ".bashrc", watch_file },
    { ".zshenv", watch_file },
    { ".zprofile", watch_file },
    { ".zshrc", watch_file },
    { ".zlogin", watch_file },
    { ".ssh/authorized_keys", watch_file },
    { ".ssh/config", watch_file },
    /* The key the helper trusts. */
    { AUDIT_HELPER_DIR "/" AUDIT_KEY_FILE, watch_file },
    /* SIP's own, on the volume that can be written. */
    { "/Library/Apple", watch_guarded },
    { "/Library/SystemExtensions", watch_guarded },
    { "/Library/Application Support/com.apple.TCC", watch_guarded },
    { "/private/var/db/ConfigurationProfiles", watch_guarded },
    { "/private/var/db/SystemPolicyConfiguration", watch_guarded },
    { "/private/var/db/KernelExtensionManagement", watch_guarded },
    { "Library/Application Support/com.apple.TCC", watch_guarded },
};
enum { entry_count = sizeof entries / sizeof entries[0] };

static watch_t *list;
static size_t list_count;

/*
 * append — add to the list; the program ends if memory runs out.
 *
 * Inputs:
 *   path  — the path, which the list takes over
 *   kind  — how it is watched
 *   owner — watch_t's
 */
static void
append(char *path, watch_kind kind, uid_t owner)
{
    list = realloc(list, (list_count + 1) * sizeof *list);
    if (list == NULL || path == NULL) {
        abort();
    }
    list[list_count++] = (watch_t){ path, kind, owner };
}

/*
 * watch_home_folders — see watch_list.h.
 */
void
watch_home_folders(void (^each)(const char *folder, uid_t owner))
{
    DIR *users = opendir("/Users");
    struct dirent *entry;

    while (users != NULL && (entry = readdir(users)) != NULL) {
        char path[1100];
        struct stat info;

        snprintf(path, sizeof path, "/Users/%s", entry->d_name);
        if (entry->d_name[0] != '.' && strcmp(entry->d_name, "Shared") != 0 && lstat(path, &info) == 0 &&
            S_ISDIR(info.st_mode)) {
            each(path, info.st_uid);
        }
    }
    if (users != NULL) {
        closedir(users);
    }
}

/*
 * watch_list — see watch_list.h.
 */
const watch_t *
watch_list(size_t *count)
{
    if (list == NULL) {
        for (size_t i = 0; i < entry_count; i++) {
            if (entries[i].path[0] == '/') {
                append(strdup(entries[i].path), entries[i].kind, WATCH_SYSTEM);
            }
        }
        watch_home_folders(^(const char *folder, uid_t owner) {
            for (size_t i = 0; i < entry_count; i++) {
                char *path = NULL;

                if (entries[i].path[0] != '/') {
                    asprintf(&path, "%s/%s", folder, entries[i].path);
                    append(path, entries[i].kind, owner);
                }
            }
        });
    }
    *count = list_count;
    return list;
}

/*
 * watch_kind_of — see watch_list.h.
 */
watch_kind
watch_kind_of(const char *path)
{
    static const char *const noise[] = { "/.DS_Store", "/ammonia/core/infect.log" };
    size_t count, length = strlen(path);
    const watch_t *watched = watch_list(&count);

    for (size_t i = 0; i < sizeof noise / sizeof noise[0]; i++) {
        size_t tail = strlen(noise[i]);

        if (length >= tail && strcmp(path + length - tail, noise[i]) == 0) {
            return watch_none;
        }
    }
    for (size_t i = 0; i < count; i++) {
        size_t whole = strlen(watched[i].path);

        if (strncmp(path, watched[i].path, whole) == 0 &&
            (path[whole] == '\0' || (path[whole] == '/' && watched[i].kind != watch_file))) {
            return watched[i].kind;
        }
    }
    return watch_none;
}

/*
 * watch_is_loader — see watch_list.h.
 */
bool
watch_is_loader(const char *value, size_t length)
{
    static const char *const folders[] = { "/private/var/ammonia/core/", "/var/ammonia/core/" };
    const char *end = value + length;

    while (value < end) {
        const char *colon = memchr(value, ':', (size_t)(end - value));
        size_t part = (size_t)((colon != NULL ? colon : end) - value);
        bool known = part == 0;

        for (size_t i = 0; i < sizeof folders / sizeof folders[0]; i++) {
            size_t folder = strlen(folders[i]);

            known = known || (part > folder && memcmp(value, folders[i], folder) == 0 &&
                              memchr(value + folder, '/', part - folder) == NULL);
        }
        if (!known) {
            return false;
        }
        value += part + 1;
    }
    return true;
}
