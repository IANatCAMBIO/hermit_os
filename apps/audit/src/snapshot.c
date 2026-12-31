/*
 * snapshot.c — the Mac as it is now.
 */
#include "snapshot.h"

#include "watch_list.h"

#include <CommonCrypto/CommonDigest.h>
#include <Security/Security.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <libproc.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/attr.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <unistd.h>

/* A file larger than this is none of those looked for; its size is recorded. */
static const off_t hash_max = 256 << 20;
/* Folders inside folders are followed this far. */
enum { depth_max = 12 };

/* What csrutil reads: a bit set is a protection that is off.  In libSystem,
 * with no header; the bits are those of xnu's bsd/sys/csr.h. */
extern int csr_get_active_config(uint32_t *config);

/*
 * has_extension — whether a name ends so.
 *
 * Inputs:
 *   name      — the name or path
 *   extension — the extension, with its dot
 *
 * Output: true if so.
 */
static bool
has_extension(const char *name, const char *extension)
{
    const char *end = strrchr(name, '.');

    return end != NULL && strcmp(end, extension) == 0;
}

/* ── Signatures ─────────────────────────────────────────────────────────────── */

/* A signature that was checked, and the program it is of as it was then. */
typedef struct {
    char *path;
    char *signer;
    bool good;
    struct stat info;
} checked_t;

/*
 * copy_string — a CFString as C text.
 *
 * Inputs:
 *   string — the string, or NULL
 *   out    — receives it; empty for none
 *   size   — the room in out
 */
static void
copy_string(CFTypeRef string, char *out, size_t size)
{
    if (string == NULL || CFGetTypeID(string) != CFStringGetTypeID() ||
        !CFStringGetCString(string, out, (CFIndex)size, kCFStringEncodingUTF8)) {
        out[0] = '\0';
    }
}

/*
 * describe_signer — who signed a program, once its signature is known good.
 * An ad-hoc signature says nothing of who, so its code's hash is given.
 *
 * Inputs:
 *   signing — the signing information
 *   out     — receives it
 *   size    — the room in out
 */
static void
describe_signer(CFDictionaryRef signing, char *out, size_t size)
{
    CFArrayRef chain = CFDictionaryGetValue(signing, kSecCodeInfoCertificates);
    CFDataRef hash = CFDictionaryGetValue(signing, kSecCodeInfoUnique);
    char ident[256], who[256];

    copy_string(CFDictionaryGetValue(signing, kSecCodeInfoIdentifier), ident, sizeof ident);
    copy_string(CFDictionaryGetValue(signing, kSecCodeInfoTeamIdentifier), who, sizeof who);
    if (who[0] == '\0' && chain != NULL && CFArrayGetCount(chain) > 0) {
        CFStringRef name = SecCertificateCopySubjectSummary(
            (SecCertificateRef)(uintptr_t)CFArrayGetValueAtIndex(chain, 0));

        copy_string(name, who, sizeof who);
        if (name != NULL) {
            CFRelease(name);
        }
    }
    if (who[0] == '\0') {
        size_t used = (size_t)snprintf(who, sizeof who, "nobody, code ");

        for (CFIndex i = 0; hash != NULL && i < CFDataGetLength(hash) && used + 3 < sizeof who; i++) {
            used += (size_t)snprintf(who + used, sizeof who - used, "%02x", CFDataGetBytePtr(hash)[i]);
        }
    }
    snprintf(out, size, "signed by %s as %s", who, ident);
}

/*
 * remembered_signer — a program's signer, from the last check if the program
 * has not changed since: its change time moves with any write, and only root
 * can set the clock back.  A check that failed is made again each time: an app
 * looked at while it is being installed has its program before the rest of it,
 * and the program does not change when the rest arrives.
 *
 * Inputs:
 *   code    — the app's code
 *   signing — its signing information
 *   program — the app's main program
 *
 * Output: the text, kept.
 */
static const char *
remembered_signer(SecStaticCodeRef code, CFDictionaryRef signing, const char *program)
{
    static checked_t *checked;
    static size_t count;
    checked_t *entry = NULL;
    struct stat info = { 0 };
    char signer[640];
    OSStatus status;

    stat(program, &info);
    for (size_t i = 0; i < count && entry == NULL; i++) {
        entry = strcmp(checked[i].path, program) == 0 ? &checked[i] : NULL;
    }
    if (entry != NULL && entry->good && entry->info.st_ino == info.st_ino && entry->info.st_dev == info.st_dev &&
        entry->info.st_size == info.st_size && entry->info.st_ctimespec.tv_sec == info.st_ctimespec.tv_sec &&
        entry->info.st_ctimespec.tv_nsec == info.st_ctimespec.tv_nsec) {
        return entry->signer;
    }
    /* The main program alone: an app's other files can be gigabytes. */
    status = SecStaticCodeCheckValidity(code, kSecCSDoNotValidateResources | kSecCSNoNetworkAccess, NULL);
    if (status == errSecSuccess) {
        describe_signer(signing, signer, sizeof signer);
    } else if (status == errSecCSUnsigned) {
        snprintf(signer, sizeof signer, "not signed");
    } else {
        snprintf(signer, sizeof signer, "signature broken (%d)", (int)status);
    }
    if (entry == NULL) {
        checked = realloc(checked, (count + 1) * sizeof *checked);
        if (checked == NULL) {
            abort();
        }
        entry = &checked[count++];
        *entry = (checked_t){ .path = strdup(program) };
    }
    free(entry->signer);
    entry->signer = strdup(signer);
    entry->good = status == errSecSuccess;
    entry->info = info;
    return entry->signer;
}

/*
 * add_signed — record who signed an app or another bundle.
 *
 * Inputs:
 *   text — the records
 *   kind — the record's: "app" or "file"
 *   path — the bundle
 */
static void
add_signed(record_text *text, const char *kind, const char *path)
{
    CFURLRef url = CFURLCreateFromFileSystemRepresentation(NULL, (const UInt8 *)path, (CFIndex)strlen(path), true);
    SecStaticCodeRef code = NULL;
    CFDictionaryRef signing = NULL;
    CFURLRef program = NULL;
    char program_path[PATH_MAX];

    if (url != NULL && SecStaticCodeCreateWithPath(url, kSecCSDefaultFlags, &code) == errSecSuccess &&
        SecCodeCopySigningInformation(code, kSecCSSigningInformation, &signing) == errSecSuccess) {
        program = CFDictionaryGetValue(signing, kSecCodeInfoMainExecutable);
    }
    if (program != NULL &&
        CFURLGetFileSystemRepresentation(program, true, (UInt8 *)program_path, sizeof program_path)) {
        RECORD_ADD(text, kind, path, remembered_signer(code, signing, program_path));
    } else {
        RECORD_ADD(text, kind, path, "cannot be read");
    }
    if (signing != NULL) {
        CFRelease(signing);
    }
    if (code != NULL) {
        CFRelease(code);
    }
    if (url != NULL) {
        CFRelease(url);
    }
}

/*
 * add_apps — record the apps in a folder.
 *
 * Inputs:
 *   text   — the records
 *   folder — the folder
 */
static void
add_apps(record_text *text, const char *folder)
{
    struct dirent **names;
    int count = scandir(folder, &names, NULL, alphasort);

    for (int i = 0; i < count; i++) {
        char path[PATH_MAX];

        if (has_extension(names[i]->d_name, ".app")) {
            snprintf(path, sizeof path, "%s/%s", folder, names[i]->d_name);
            add_signed(text, "app", path);
        }
        free(names[i]);
    }
    if (count >= 0) {
        free(names);
    }
}

/* ── Files ──────────────────────────────────────────────────────────────── */

/*
 * hash_file — the SHA-256 of an open file.
 *
 * Inputs:
 *   file — the descriptor
 *   hex  — receives it in hex
 *
 * Output: false if it cannot be read.
 */
static bool
hash_file(int file, char hex[2 * CC_SHA256_DIGEST_LENGTH + 1])
{
    static unsigned char block[1 << 16];
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_CTX context;
    ssize_t got;

    CC_SHA256_Init(&context);
    while ((got = read(file, block, sizeof block)) > 0) {
        CC_SHA256_Update(&context, block, (CC_LONG)got);
    }
    CC_SHA256_Final(digest, &context);
    for (size_t i = 0; i < sizeof digest; i++) {
        snprintf(hex + 2 * i, 3, "%02x", digest[i]);
    }
    return got == 0;
}

/*
 * add_file — record a file, following a link to one.
 *
 * In a home folder only what belongs to its owner is hashed: a link there
 * could otherwise have the helper, which is root, tell about a file its
 * owner may not read.
 *
 * Inputs:
 *   text  — the records
 *   path  — the file
 *   owner — watch_t's
 */
static void
add_file(record_text *text, const char *path, uid_t owner)
{
    char link[PATH_MAX] = "", hex[2 * CC_SHA256_DIGEST_LENGTH + 1], value[PATH_MAX + 160];
    ssize_t length = readlink(path, link, sizeof link - 1);
    int file = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
    struct stat info;

    link[length > 0 ? length : 0] = '\0';
    if (file < 0 && errno == ENOENT && length < 0) {
        return;
    }
    if (file < 0 || fstat(file, &info) != 0) {
        snprintf(value, sizeof value, "cannot be read: %s", strerror(errno));
    } else if (!S_ISREG(info.st_mode)) {
        snprintf(value, sizeof value, "not a file, mode %o, owner %u:%u", info.st_mode, info.st_uid, info.st_gid);
    } else if ((owner != WATCH_SYSTEM && info.st_uid != owner) || info.st_size > hash_max) {
        snprintf(value, sizeof value, "not hashed, %lld bytes, mode %o, owner %u:%u", (long long)info.st_size,
                 info.st_mode & ALLPERMS, info.st_uid, info.st_gid);
    } else if (hash_file(file, hex)) {
        snprintf(value, sizeof value, "%s, mode %o, owner %u:%u", hex, info.st_mode & ALLPERMS, info.st_uid,
                 info.st_gid);
    } else {
        snprintf(value, sizeof value, "cannot be read: %s", strerror(errno));
    }
    if (file >= 0) {
        close(file);
    }
    if (length > 0) {
        size_t used = strlen(value);

        snprintf(value + used, sizeof value - used, ", link to %s", link);
    }
    RECORD_ADD(text, "file", path, value);
}

/*
 * add_tree — record a folder and all in it.  A link to a folder is recorded,
 * not followed, and a bundle is one record, its signature: a sign-in plug-in
 * has hundreds of files.
 *
 * Inputs:
 *   text  — the records
 *   path  — the folder; nothing is recorded if there is none
 *   owner — watch_t's
 *   depth — how far down it is
 */
static void
add_tree(record_text *text, const char *path, uid_t owner, int depth)
{
    struct dirent **names;
    struct stat info;
    char value[96];
    int count;

    if (lstat(path, &info) != 0) {
        return;
    }
    if (!S_ISDIR(info.st_mode)) {
        add_file(text, path, owner);
        return;
    }
    if (depth > 0 && has_extension(path, ".bundle")) {
        add_signed(text, "file", path);
        return;
    }
    count = depth < depth_max ? scandir(path, &names, NULL, alphasort) : -1;
    snprintf(value, sizeof value, "folder, mode %o, owner %u:%u%s", info.st_mode & ALLPERMS, info.st_uid,
             info.st_gid, count < 0 ? ", cannot be read" : "");
    RECORD_ADD(text, "file", path, value);
    for (int i = 0; i < count; i++) {
        const char *name = names[i]->d_name;
        char child[PATH_MAX];

        if (strcmp(name, ".") != 0 && strcmp(name, "..") != 0 &&
            snprintf(child, sizeof child, "%s/%s", path, name) < (int)sizeof child &&
            watch_kind_of(child) != watch_none) {
            add_tree(text, child, owner, depth + 1);
        }
        free(names[i]);
    }
    if (count >= 0) {
        free(names);
    }
}

/* ── Programs and settings ──────────────────────────────────────────────── */

/*
 * add_programs — record the system extensions that are running: the
 * firewall's, and those of security products.
 *
 * Inputs:
 *   text — the records
 */
static void
add_programs(record_text *text)
{
    static const char folder[] = "/Library/SystemExtensions/";
    record_text seen = { 0 };
    int room = proc_listallpids(NULL, 0) + 64;
    pid_t *pids = calloc((size_t)room, sizeof *pids);
    int count = pids != NULL ? proc_listallpids(pids, room * (int)sizeof *pids) : 0;

    for (int i = 0; i < count; i++) {
        char path[PROC_PIDPATHINFO_MAXSIZE], *name, *end;

        /* <folder><UUID>/<name>.systemextension/… */
        if (proc_pidpath(pids[i], path, sizeof path) <= 0 || strncmp(path, folder, sizeof folder - 1) != 0 ||
            (name = strchr(path + sizeof folder - 1, '/')) == NULL ||
            (end = strstr(++name, ".systemextension/")) == NULL) {
            continue;
        }
        *end = '\0';
        if (seen.bytes == NULL || strstr(seen.bytes, name) == NULL) {
            RECORD_ADD(&seen, name);
            RECORD_ADD(text, "program", name, "running");
        }
    }
    free(seen.bytes);
    free(pids);
}

/*
 * add_answer — record the first line a command prints.
 *
 * Inputs:
 *   text    — the records
 *   name    — the setting
 *   command — the command, a constant with its full path
 */
static void
add_answer(record_text *text, const char *name, const char *command)
{
    char line[256] = "";
    FILE *output = popen(command, "r");

    if (output != NULL) {
        if (fgets(line, sizeof line, output) != NULL) {
            line[strcspn(line, "\n")] = '\0';
        }
        pclose(output);
    }
    RECORD_ADD(text, "setting", name, line[0] != '\0' ? line : "cannot be read");
}

/*
 * system_volume_sealed — whether macOS runs from its sealed volume.
 *
 * Output: true if so.
 */
static bool
system_volume_sealed(void)
{
    struct attrlist wanted = { .bitmapcount = ATTR_BIT_MAP_COUNT, .volattr = ATTR_VOL_INFO | ATTR_VOL_CAPABILITIES };
    struct {
        uint32_t size;
        vol_capabilities_attr_t can;
    } __attribute__((packed, aligned(4))) answer;

    return getattrlist("/", &wanted, &answer, sizeof answer, 0) == 0 &&
           (answer.can.capabilities[VOL_CAPABILITIES_FORMAT] & VOL_CAP_FMT_SEALED) != 0;
}

/*
 * add_settings — record the settings the Mac's security rests on.
 *
 * Inputs:
 *   text — the records
 */
static void
add_settings(record_text *text)
{
    static const struct {
        uint32_t bit;
        const char *name;
    } protections[] = {
        { 1 << 1, "SIP: system files" },
        { 1 << 2, "SIP: debugging and injection" },
        { 1 << 6, "SIP: NVRAM" },
        { 1 << 0, "SIP: kernel extensions" },
        { 1 << 5, "SIP: DTrace" },
        { 1 << 11, "Only a sealed macOS starts" },
    };
    uint32_t off = 0;
    bool known = csr_get_active_config(&off) == 0;
    char arguments[1024] = "";
    size_t size = sizeof arguments;

    for (size_t i = 0; i < sizeof protections / sizeof protections[0]; i++) {
        RECORD_ADD(text, "setting", protections[i].name,
                   !known ? "cannot be read" : (off & protections[i].bit) != 0 ? "off" : "on");
    }
    RECORD_ADD(text, "setting", "System volume", system_volume_sealed() ? "sealed" : "NOT sealed");
    sysctlbyname("kern.bootargs", arguments, &size, NULL, 0);
    RECORD_ADD(text, "setting", "Boot arguments", arguments[0] != '\0' ? arguments : "none");
    add_answer(text, "Gatekeeper", "/usr/sbin/spctl --status 2>&1");
    add_answer(text, "FileVault", "/usr/bin/fdesetup status 2>&1");
    add_answer(text, "Firewall", "/usr/libexec/ApplicationFirewall/socketfilterfw --getglobalstate 2>&1");
}

/*
 * snapshot_take — see snapshot.h.
 */
void
snapshot_take(record_text *text)
{
    size_t count;
    const watch_t *watched = watch_list(&count);

    add_settings(text);
    add_programs(text);
    for (size_t i = 0; i < count; i++) {
        if (watched[i].kind == watch_file) {
            add_file(text, watched[i].path, watched[i].owner);
        } else if (watched[i].kind == watch_tree) {
            add_tree(text, watched[i].path, watched[i].owner, 0);
        }
    }
    add_apps(text, "/Applications");
    watch_home_folders(^(const char *folder, uid_t owner) {
        char path[1200];

        (void)owner;
        snprintf(path, sizeof path, "%s/Applications", folder);
        add_apps(text, path);
    });
}
