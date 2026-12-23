/* ===========================================================================
 * cdb.c — the database facts and passes (see cdb.h)
 * =========================================================================== */

#include "cdb.h"
#include "app_files.h"
#include "vault_file.h"
#include "vault_proof.h"

#include <CommonCrypto/CommonDigest.h>
#include <dirent.h>
#include <libproc.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <limits.h>
#include <sys/param.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

/* Bytes per read when hashing. */
#define SHA_CHUNK 65536

/* Month names for the stamp: a table of our own rather than strftime's
 * "%b", whose answer follows the locale while the rest of the sentence is
 * English.                                                                 */
static const char * const month_names[12] = {
    "Jan", "Feb", "Mar", "Apr", "May", "Jun",
    "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"
};

/* The tooltip of a verdict that has no words of its own. */
#define DETAIL_PASSED    "PRAGMA integrity_check and PRAGMA foreign_key_check " \
                         "both passed against this file."
#define DETAIL_SILENT    "The check gave no further detail."
#define DETAIL_UNCHECKED "Nothing has verified this database yet.  Choose Check Databases Now."
#define DETAIL_PROVED    "The file is complete, and Vault opened exactly these bytes with your " \
                         "key and found every block of the contents sound: %s."
#define DETAIL_OUTDATED  "The file is complete, but it has changed since Vault last verified its " \
                         "contents: %s.  Another device or app may have saved it.  Unlock it in " \
                         "Vault to verify it as it is now."
#define DETAIL_CHECKING  "The check is running; the verdict lands here."

/* The names of the running KeePass apps cdb_peers_read looks for: Vault,
 * and the others that open the same file.                                  */
static const char * const keepass_apps[] = { "Vault", "MacPass", "KeePassXC", "Strongbox" };

/* The prefix of the keys that record each database's backup passes. */
static const char * const key_prefixes[cdb_which_count] = { "", SHARED_VAULT_KEY_PREFIX };

/* Bytes enough for a prefix and any backup setting's key. */
#define KEY_MAX 64

/*
 * cdb_take_message — see cdb.h.
 */
void
cdb_take_message(char **slot, char *message)
{
    if (slot != NULL) {
        *slot = message;
    } else {
        free(message);
    }
}

/*
 * cdb_words — see cdb.h.
 */
char *
cdb_words(const char *fmt, ...)
{
    va_list ap;
    char   *out = NULL;
    va_start(ap, fmt);
    if (vasprintf(&out, fmt, ap) < 0) {
        out = NULL;
    }
    va_end(ap);
    return out;
}

/* ── Opening ─────────────────────────────────────────────────────────────── */

/*
 * cdb_open — see cdb.h.
 */
shared_db *
cdb_open(const char *path, cdb_open_kind *kind, char **err)
{
    bool       existed = access(path, F_OK) == 0;
    shared_db *db      = shared_db_open(path, err);
    if (db != NULL && kind != NULL) {
        *kind = existed ? cdb_open_adopted : cdb_open_created;
    }
    return db;
}

/* ── What the file holds ─────────────────────────────────────────────────── */

/*
 * cdb_totals_read — see cdb.h.
 */
int
cdb_totals_read(shared_db *db, cdb_totals *out, char **err)
{
    static const char sql[] =
        "SELECT (SELECT COUNT(*) FROM notes WHERE " SHARED_DB_NOTE_VISIBLE_SQL "),"
        "       (SELECT COUNT(*) FROM tasks WHERE deleted = 0),"
        "       (SELECT COUNT(*) FROM tags)";
    sqlite3      *handle = shared_db_handle(db);
    sqlite3_stmt *stmt   = NULL;
    memset(out, 0, sizeof *out);
    if (sqlite3_prepare_v2(handle, sql, -1, &stmt, NULL) != SQLITE_OK ||
        sqlite3_step(stmt) != SQLITE_ROW) {
        cdb_take_message(err, cdb_words("cannot count: %s", sqlite3_errmsg(handle)));
        sqlite3_finalize(stmt);
        return -1;
    }
    out->notes = sqlite3_column_int64(stmt, 0);
    out->tasks = sqlite3_column_int64(stmt, 1);
    out->tags  = sqlite3_column_int64(stmt, 2);
    sqlite3_finalize(stmt);
    return 0;
}

/*
 * cdb_file_size — see cdb.h.
 */
int64_t
cdb_file_size(const char *path)
{
    struct stat st;
    return stat(path, &st) == 0 ? (int64_t)st.st_size : -1;
}

/*
 * cdb_file_sha256 — see cdb.h.
 */
char *
cdb_file_sha256(const char *path)
{
    FILE *f = fopen(path, "rb");
    if (f == NULL) {
        return NULL;
    }
    CC_SHA256_CTX  ctx;
    unsigned char *buf = malloc(SHA_CHUNK);
    size_t         n;                /* bytes in the current chunk          */
    CC_SHA256_Init(&ctx);
    while ((n = fread(buf, 1, SHA_CHUNK, f)) > 0) {
        CC_SHA256_Update(&ctx, buf, (CC_LONG)n);
    }
    bool bad = ferror(f) != 0;       /* a short read that was an error      */
    free(buf);
    fclose(f);
    if (bad) {
        return NULL;
    }
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(digest, &ctx);
    char *hex = malloc(VAULT_PROOF_HEX_SIZE);
    vault_proof_hex(digest, hex);
    return hex;
}

/* ── The integrity check ─────────────────────────────────────────────────── */

/*
 * cdb_health_check_file — see cdb.h.
 */
void
cdb_health_check_file(const char *path, cdb_health *out)
{
    int   ran    = 0;                /* the checks executed                 */
    char *detail = NULL;             /* the findings, one per line          */
    char *err    = NULL;             /* why the checks did not run          */
    int   rc     = shared_db_check_file(path, 1, &ran, &detail, &err);
    cdb_health_clear(out);
    out->ok   = rc == 0;
    out->ran  = ran != 0;
    out->when = (int64_t)time(NULL);
    if (rc == 1) {
        out->detail = detail;
        detail      = NULL;
    } else if (rc < 0) {
        out->detail = cdb_words("cannot check %s: %s", path, err != NULL ? err : "unknown error");
    }
    free(detail);
    free(err);
}

/*
 * cdb_health_clear — see cdb.h.
 */
void
cdb_health_clear(cdb_health *health)
{
    free(health->detail);
    memset(health, 0, sizeof *health);
}

/*
 * cdb_health_words — see cdb.h.
 */
int
cdb_health_words(const cdb_health *health, bool checking, int64_t now,
                 char **summary, char **detail)
{
    if (checking) {
        *summary = strdup("Checking\xe2\x80\xa6");
        *detail  = strdup(DETAIL_CHECKING);
        return 0;
    }
    if (health == NULL || health->when == 0) {
        *summary = strdup("Not checked");
        *detail  = strdup(DETAIL_UNCHECKED);
        return 0;
    }
    if (health->ok && (health->proved_at > 0 || health->outdated_at > 0)) {
        bool  proved = health->proved_at > 0;
        char *at     = cdb_stamp(proved ? health->proved_at : health->outdated_at, now);
        *summary = proved ? cdb_words("Contents verified \xe2\x80\x94 %s", at)
                          : strdup("Structure intact \xe2\x80\x94 changed since verified");
        *detail  = cdb_words(proved ? DETAIL_PROVED : DETAIL_OUTDATED, at);
        free(at);
        return 1;
    }
    const char *pass  = health->sealed ? "Structure intact \xe2\x80\x94 checked"
                                       : "Healthy \xe2\x80\x94 checked";
    const char *lead  = health->ok  ? pass
                      : health->ran ? "Problems found \xe2\x80\x94"
                                    : "Check did not complete \xe2\x80\x94";
    char       *stamp = cdb_stamp(health->when, now);
    *summary = cdb_words("%s %s", lead, stamp);
    free(stamp);
    /* A failed check with no words must not borrow the sentence that says
     * both checks passed.                                                  */
    *detail = strdup(health->detail != NULL ? health->detail
                   : health->ok             ? DETAIL_PASSED
                                            : DETAIL_SILENT);
    return health->ok ? 1 : -1;
}

/* ── Backups ─────────────────────────────────────────────────────────────── */

/*
 * cdb_backup_run — see cdb.h.
 */
cdb_backup_result
cdb_backup_run(cdb_which which, const char *path, const char *vault, bool periodic,
               char **message)
{
    char      *why = NULL;           /* why the connection did not open     */
    shared_db *db  = shared_db_open_existing(path, &why);
    if (db == NULL) {
        cdb_take_message(message, cdb_words("Backup failed: %s", why != NULL ? why : "unknown error"));
        free(why);
        return cdb_backup_failed;
    }
    char *out = NULL;                /* the new backup's path               */
    char *err = NULL;                /* the module's message                */
    int   rc;                        /* 1 made, 0 none needed, -1 failed    */
    int   copy = 0;                  /* vault_copy_update's answer          */
    if (which == cdb_vault) {
        vault_series vs;
        vault_series_init(&vs, vault);
        rc = periodic
             ? shared_series_backup_if_due(db, &vs.series, time(NULL), &out, &err)
             : (shared_series_backup(db, &vs.series, &out, &err) == 0 ? 1 : -1);
        if (rc >= 0 && cdb_policy_value(db, SHARED_SETTING_BACKUP_ENABLED) != 0) {
            copy = vault_copy_update(db, vault, &err);
        }
    } else {
        rc = periodic
             ? shared_db_backup_if_due(db, time(NULL), &out, &err)
             : (shared_db_backup(db, &out, &err) == 0 ? 1 : -1);
        if (rc > 0 && app_files_backup(db, path, &err) != 0) {
            rc = -1;
        }
    }
    if (copy != 0) {                 /* the window shows it, and that it was mended */
        shared_settings_set(db, SHARED_VAULT_KEY_PREFIX SHARED_SETTING_BACKUP_LAST_ERROR, copy < 0 ? err : NULL, NULL);
    }
    shared_db_close(db);

    cdb_backup_result result;
    char             *text = NULL;
    if (copy < 0) {
        result = cdb_backup_made_with_problem;
        text   = cdb_words("The backups are fine, but %s", err != NULL ? err : "the fixed-name copy failed");
    } else if (rc > 0) {
        const char *slash = out != NULL ? strrchr(out, '/') : NULL;
        result = cdb_backup_made;
        text   = cdb_words("Backed up to %s", slash != NULL ? slash + 1 : "?");
    } else if (rc < 0 && out != NULL) {
        /* The copy was made and verified; what came after it (pruning the
         * oldest backups) failed — the module's message says both.        */
        result = cdb_backup_made_with_problem;
        text   = cdb_words("Backup made with a problem: %s", err != NULL ? err : "unknown error");
    } else if (rc < 0) {
        result = cdb_backup_failed;
        text   = cdb_words("Backup failed: %s", err != NULL ? err : "unknown error");
    } else {
        result = cdb_backup_none;
    }
    free(out);
    free(err);
    cdb_take_message(message, text);
    return result;
}

/*
 * peer_names — the peers of one kind as a phrase, "Notes (pid 812), Tasks
 * (pid 813) and this app".
 *
 * Inputs:
 *   peers, count — cdb_peers_read's answer
 *   holds        — which kind: those with the file open, or the others
 *
 * Output: the names (free it), empty when there are none.
 */
static char *
peer_names(const cdb_peer *peers, size_t count, bool holds)
{
    size_t total = 0;
    for (size_t i = 0; i < count; i++) {
        total += peers[i].holds == holds;
    }
    char  *names = strdup("");
    size_t done  = 0;
    for (size_t i = 0; i < count; i++) {
        if (peers[i].holds != holds) {
            continue;
        }
        const char *joint = done == 0 ? "" : done + 1 == total ? " and " : ", ";
        char       *more  = peers[i].pid == getpid()
            ? cdb_words("%s%sthis app", names, joint)
            : cdb_words("%s%s%s (pid %d)", names, joint, peers[i].name, (int)peers[i].pid);
        free(names);
        names = more;
        done++;
    }
    return names;
}

/*
 * cdb_peers_list — see cdb.h.
 */
char *
cdb_peers_list(const cdb_peer *peers, size_t count)
{
    char *list = strdup(count == 0 ? "None" : "");
    for (size_t i = 0; i < count; i++) {
        char *more = cdb_words("%s%s\xe2\x80\xa2 %s (pid %d)", list, i == 0 ? "" : "\n",
                               peers[i].pid == getpid() ? "This app" : peers[i].name, (int)peers[i].pid);
        free(list);
        list = more;
    }
    return list;
}

/*
 * cdb_restore_guard — see cdb.h.
 */
int
cdb_restore_guard(const char *path, void *ctx, char **err)
{
    cdb_peer *peers = NULL;
    size_t    count = 0;
    if (cdb_peers_read(*(const cdb_which *)ctx, path, &peers, &count) != 0) {
        *err = cdb_words("cannot tell which apps have the database open, so it was not replaced");
        return -1;
    }
    if (count == 0) {
        return 0;
    }
    char *open    = peer_names(peers, count, true);
    char *running = peer_names(peers, count, false);
    *err = open[0] != '\0'
        ? cdb_words("the database is open in %s%s%s%s: quit %s and restore again", open,
                    running[0] != '\0' ? ", and " : "", running,
                    running[0] != '\0' ? " may have it unlocked" : "", count == 1 ? "it" : "them")
        : cdb_words("%s may have the database unlocked and would save over the restored one: "
                    "quit %s and restore again", running, count == 1 ? "it" : "them");
    free(open);
    free(running);
    free(peers);
    return -1;
}

/*
 * cdb_other_holders — see cdb.h.
 */
char *
cdb_other_holders(const char *path)
{
    cdb_peer *peers = NULL;
    size_t    count = 0;
    size_t    others = 0;
    if (cdb_peers_read(cdb_shared, path, &peers, &count) != 0) {
        return NULL;
    }
    for (size_t i = 0; i < count; i++) {
        if (peers[i].pid != getpid()) {
            peers[others++] = peers[i];
        }
    }
    char *names = peer_names(peers, others, true);
    free(peers);
    return names;
}

/*
 * cdb_kind_of_backup — see cdb.h.
 */
cdb_backup_kind
cdb_kind_of_backup(const char *path)
{
    static const char    sqlite[]  = "SQLite format 3";
    static const uint8_t keepass[] = { 0x03, 0xD9, 0xA2, 0x9A };
    static const uint8_t gzip[]    = { 0x1F, 0x8B };
    const char *name = strrchr(path, '/') != NULL ? strrchr(path, '/') + 1 : path;
    char        head[sizeof sqlite] = "";
    FILE       *f = fopen(path, "rb");
    if (f == NULL) {
        return cdb_kind_none;
    }
    size_t got = fread(head, 1, sizeof head, f);
    fclose(f);
    if (got == sizeof head && memcmp(head, sqlite, sizeof sqlite) == 0) {
        return cdb_kind_shared;
    }
    if (got >= sizeof keepass && memcmp(head, keepass, sizeof keepass) == 0) {
        return cdb_kind_vault;
    }
    return got >= sizeof gzip && memcmp(head, gzip, sizeof gzip) == 0
           && strncmp(name, APP_FILES_PREFIX, strlen(APP_FILES_PREFIX)) == 0 ? cdb_kind_files : cdb_kind_none;
}

/*
 * cdb_restore — see cdb.h.
 */
int
cdb_restore(const char *path, const char *backup, char **message)
{
    char *safety = NULL;             /* the backup of the file replaced     */
    char *aside  = NULL;             /* where the file replaced went        */
    char *err    = NULL;             /* the module's message                */
    cdb_which which = cdb_shared;    /* for the guard                       */
    int   rc     = shared_db_restore(path, backup, cdb_restore_guard, &which, &safety, &aside, &err);
    const char *name = strrchr(backup, '/') != NULL ? strrchr(backup, '/') + 1 : backup;
    if (rc == 0) {
        cdb_take_message(message, safety != NULL
            ? cdb_words("Restored %s; the database it replaced is in %s and backed up as %s",
                    name, aside, strrchr(safety, '/') + 1)
            : cdb_words("Restored %s; the database it replaced is in %s (it could not be backed up)",
                    name, aside));
    } else {
        cdb_take_message(message, cdb_words("Restore failed: %s", err != NULL ? err : "unknown error"));
    }
    free(safety);
    free(aside);
    free(err);
    return rc;
}

/*
 * cdb_policy_value — see cdb.h.
 */
int64_t
cdb_policy_value(shared_db *db, const char *key)
{
    int64_t value = 0;
    shared_backup_policy_get(db, key, &value, NULL);
    return value;
}

/*
 * cdb_backup_time — see cdb.h.
 */
int64_t
cdb_backup_time(shared_db *db, cdb_which which, const char *key)
{
    char    full[KEY_MAX];
    int64_t value = 0;
    snprintf(full, sizeof full, "%s%s", key_prefixes[which], key);
    shared_settings_get_int(db, full, 0, &value, NULL);
    return value;
}

/*
 * cdb_policy_store — see cdb.h.
 */
int
cdb_policy_store(shared_db *db, const char *key, int64_t value, char **err)
{
    char text[32];                   /* the value as shared_settings holds it */
    snprintf(text, sizeof text, "%lld", (long long)value);
    return shared_settings_set(db, key, text, err);
}

/*
 * cdb_cadence_words — see cdb.h.
 */
char *
cdb_cadence_words(int64_t interval_min, int64_t last)
{
    static const struct {
        int64_t     minutes;
        const char *name;
    } units[] = { { 7 * 24 * 60, "week" }, { 24 * 60, "day" }, { 60, "hour" }, { 1, "minute" } };

    if (interval_min <= 0) {
        return strdup("Backs up only on Back Up Now");
    }
    size_t u = 0;
    while (interval_min % units[u].minutes != 0) {   /* a minute divides them all */
        u++;
    }
    int64_t   n        = interval_min / units[u].minutes;
    char      at[16]   = "";         /* the time of day, when there is one  */
    time_t    next     = (time_t)(last + interval_min * 60);
    struct tm next_tm;
    if (last > 0 && interval_min % (24 * 60) == 0 && localtime_r(&next, &next_tm) != NULL) {
        strftime(at, sizeof at, " @ %H:%M", &next_tm);
    }
    return n == 1 ? cdb_words("Backs up once every %s%s", units[u].name, at)
                  : cdb_words("Backs up once every %lld %ss%s", (long long)n, units[u].name, at);
}

/*
 * cdb_last_backup_words — see cdb.h.
 */
char *
cdb_last_backup_words(shared_db *db, cdb_which which, int64_t now)
{
    char    key[KEY_MAX];
    int64_t made = cdb_backup_time(db, which, SHARED_SETTING_BACKUP_LAST_AT);
    int64_t same = cdb_backup_time(db, which, SHARED_SETTING_BACKUP_SAME_AT);
    char   *why  = NULL;             /* why the last pass failed, if it did */
    snprintf(key, sizeof key, "%s%s", key_prefixes[which], SHARED_SETTING_BACKUP_LAST_ERROR);
    shared_settings_get(db, key, &why, NULL);

    char *made_at = cdb_stamp(made, now);
    char *same_at = cdb_stamp(same, now);
    bool  failed  = why != NULL && why[0] != '\0';
    char *text    = cdb_words("%s%s%s%s%s%s",
                              made > 0 ? "Last backup " : same > 0 ? "Already backed up" : "No backup made yet",
                              made > 0 ? made_at : "",
                              same > made ? "; unchanged as of " : "", same > made ? same_at : "",
                              failed ? "\n\xe2\x9a\xa0 The last backup pass reported: " : "",
                              failed ? why : "");
    free(made_at);
    free(same_at);
    free(why);
    return text;
}

/*
 * normalize_path — an absolute path with "." and ".." resolved and
 * repeated or trailing slashes dropped, lexically.
 *
 * Inputs:
 *   path — an absolute path
 *
 * Output: the normalised path (free it); "/" for the root.
 */
static char *
normalize_path(const char *path)
{
    size_t  len = strlen(path);
    char   *out = malloc(len + 2);
    size_t  n   = 0;                 /* characters written to out           */
    out[n++] = '/';
    const char *p = path;
    while (*p != '\0') {
        while (*p == '/') {
            p++;
        }
        const char *end = p;
        while (*end != '\0' && *end != '/') {
            end++;
        }
        size_t part = (size_t)(end - p);
        if (part == 0 || (part == 1 && p[0] == '.')) {
            /* an empty or "." component: nothing                           */
        } else if (part == 2 && p[0] == '.' && p[1] == '.') {
            while (n > 1 && out[n - 1] != '/') {
                n--;
            }
            if (n > 1) {
                n--;                 /* the slash before the dropped part   */
            }
        } else {
            if (n > 1) {
                out[n++] = '/';
            }
            memcpy(out + n, p, part);
            n += part;
        }
        p = end;
    }
    out[n] = '\0';
    return out;
}

/*
 * cdb_path_inside — see cdb.h.
 */
bool
cdb_path_inside(const char *dir, const char *other)
{
    char  *a      = normalize_path(dir);
    char  *b      = normalize_path(other);
    size_t blen   = strlen(b);
    bool   inside = strcmp(a, b) == 0 ||
                    (strncmp(a, b, blen) == 0 && (blen == 1 || a[blen] == '/'));
    free(a);
    free(b);
    return inside;
}

/* ── Who has the file open, and what a crash leaves ──────────────────────── */

/*
 * pid_holds — whether a process has `path` or its -wal / -shm open.
 *
 * Inputs:
 *   pid  — the process
 *   path — the database file, as the kernel spells it (realpath)
 *
 * Output: true when it does; false also for a process that cannot be
 *         inspected (another user's).
 */
static bool
pid_holds(pid_t pid, const char *path)
{
    int size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, NULL, 0);
    if (size <= 0) {
        return false;
    }
    struct proc_fdinfo *fds = malloc((size_t)size);
    size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, fds, size);
    bool   holds = false;
    size_t len   = strlen(path);
    for (int i = 0; !holds && i < size / (int)sizeof fds[0]; i++) {
        if (fds[i].proc_fdtype != PROX_FDTYPE_VNODE) {
            continue;
        }
        struct vnode_fdinfowithpath info;
        if (proc_pidfdinfo(pid, fds[i].proc_fd, PROC_PIDFDVNODEPATHINFO, &info, sizeof info)
                != (int)sizeof info) {
            continue;
        }
        const char *open_path = info.pvip.vip_path;
        holds = strncmp(open_path, path, len) == 0 &&
                (open_path[len] == '\0' || strcmp(open_path + len, "-wal") == 0 ||
                 strcmp(open_path + len, "-shm") == 0);
    }
    free(fds);
    return holds;
}

/*
 * is_keepass_app — whether a process of this user is one of keepass_apps.
 *
 * Inputs:
 *   pid — the process
 *
 * Output: true when it is.
 */
static bool
is_keepass_app(pid_t pid)
{
    struct proc_bsdinfo info;
    char                name[2 * MAXCOMLEN + 1];
    if (proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, sizeof info) != (int)sizeof info ||
        info.pbi_uid != getuid() || proc_name(pid, name, sizeof name) <= 0) {
        return false;
    }
    for (size_t i = 0; i < sizeof keepass_apps / sizeof *keepass_apps; i++) {
        if (strcmp(name, keepass_apps[i]) == 0) {
            return true;
        }
    }
    return false;
}

/*
 * cdb_peers_read — see cdb.h.
 */
int
cdb_peers_read(cdb_which which, const char *path, cdb_peer **out, size_t *count)
{
    *out   = NULL;
    *count = 0;
    char real[PATH_MAX];
    if (realpath(path, real) == NULL) {
        snprintf(real, sizeof real, "%s", path);
    }
    int n = proc_listallpids(NULL, 0);
    if (n <= 0) {
        return -1;
    }
    n += 16;                         /* processes started since the count   */
    pid_t *pids = calloc((size_t)n, sizeof *pids);
    n = proc_listallpids(pids, n * (int)sizeof *pids);
    if (n <= 0) {
        free(pids);
        return -1;
    }
    cdb_peer *peers = NULL;
    size_t    found = 0;
    for (int i = 0; i < n; i++) {
        bool holds = pids[i] > 0 && pid_holds(pids[i], real);
        if (!holds && (which != cdb_vault || pids[i] <= 0 || !is_keepass_app(pids[i]))) {
            continue;
        }
        peers = realloc(peers, (found + 1) * sizeof *peers);
        peers[found].pid   = pids[i];
        peers[found].holds = holds;
        if (proc_name(pids[i], peers[found].name, sizeof peers[found].name) <= 0) {
            snprintf(peers[found].name, sizeof peers[found].name, "pid %d", (int)pids[i]);
        }
        found++;
    }
    free(pids);
    *out   = peers;
    *count = found;
    return 0;
}

/*
 * cdb_leftovers_read — see cdb.h.
 */
void
cdb_leftovers_read(shared_db *db, cdb_which which, const char *path, int64_t now,
                   cdb_leftovers *out)
{
    memset(out, 0, sizeof *out);
    if (which == cdb_shared) {
        char   *wal   = cdb_words("%s-wal", path);
        int64_t bytes = cdb_file_size(wal);
        out->wal_bytes = bytes > 0 ? bytes : 0;
        free(wal);
    }
    out->claim_at   = cdb_backup_time(db, which, SHARED_SETTING_BACKUP_CLAIM_AT);
    out->claim_live = out->claim_at > 0 && out->claim_at <= now &&
                      now - out->claim_at < SHARED_BACKUP_CLAIM_LEASE_SEC;
    char *dir = shared_db_backup_dir(db, NULL);
    DIR  *d   = dir != NULL ? opendir(dir) : NULL;
    if (d != NULL) {
        struct dirent *e;
        while ((e = readdir(d)) != NULL) {
            if (strncmp(e->d_name, SHARED_DB_BACKUP_TMP_PREFIX, strlen(SHARED_DB_BACKUP_TMP_PREFIX)) == 0) {
                out->unfinished_backups++;
            }
        }
        closedir(d);
    }
    free(dir);
}

/*
 * cdb_leftovers_words — see cdb.h.
 */
char *
cdb_leftovers_words(const cdb_leftovers *left, bool backing_up, int64_t now)
{
    char *text = strdup("");
    if (left->wal_bytes > 0) {
        char *line = cdb_words("The write-ahead log holds %lld KB not yet folded into the file; the next "
                           "writer folds it in.", (long long)((left->wal_bytes + 1023) / 1024));
        char *both = cdb_words("%s%s", text, line);
        free(text);
        free(line);
        text = both;
    }
    if (left->claim_at > 0 && !backing_up) {
        char *stamp = cdb_stamp(left->claim_at, now);
        char *line  = left->claim_live
            ? cdb_words("%sA backup claim from %s is held by no pass here: another process's, or one "
                    "that crashed; it expires after %d minutes.", text[0] ? "\n" : "", stamp,
                    SHARED_BACKUP_CLAIM_LEASE_SEC / 60)
            : cdb_words("%sAn expired backup claim from %s, left by a pass that never finished; the "
                    "next poll ignores it.", text[0] ? "\n" : "", stamp);
        char *both = cdb_words("%s%s", text, line);
        free(stamp);
        free(text);
        free(line);
        text = both;
    }
    if (left->unfinished_backups > 0) {
        char *line = cdb_words("%s%d unfinished backup folder%s left in the backup folder, swept once an hour old.",
                           text[0] ? "\n" : "", left->unfinished_backups,
                           left->unfinished_backups == 1 ? "" : "s");
        char *both = cdb_words("%s%s", text, line);
        free(text);
        free(line);
        text = both;
    }
    return text;
}

/* ── Words ───────────────────────────────────────────────────────────────── */

/*
 * cdb_stamp — see cdb.h.
 */
char *
cdb_stamp(int64_t when, int64_t now)
{
    time_t    when_t = (time_t)when;
    time_t    now_t  = (time_t)now;
    struct tm when_tm;
    struct tm now_tm;
    if (localtime_r(&when_t, &when_tm) == NULL) {
        return strdup("an unknown time");
    }
    bool today = localtime_r(&now_t, &now_tm) != NULL &&
                 when_tm.tm_year == now_tm.tm_year &&
                 when_tm.tm_yday == now_tm.tm_yday;
    if (today) {
        return cdb_words("today @ %02d:%02d", when_tm.tm_hour, when_tm.tm_min);
    }
    int         day    = when_tm.tm_mday;
    int         digit  = day / 10 == 1 ? 0 : day % 10;   /* 11th, 12th, 13th */
    const char *suffix = digit == 1 ? "st" : digit == 2 ? "nd" : digit == 3 ? "rd" : "th";
    return cdb_words("%s %d%s @ %02d:%02d", month_names[when_tm.tm_mon], day, suffix,
                     when_tm.tm_hour, when_tm.tm_min);
}
