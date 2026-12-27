/*
 * vault_file_test.c — a KeePass file from the outside (src/vault_file.h):
 * the structure check on whole and damaged KDBX 4, KDBX 3 and KeePass 1
 * files, every truncation of one and every changed header byte; its
 * backups (named after it, byte for byte, none while unchanged, none of a
 * damaged file, only its own pruned); a restore, refused and made; the
 * settings of both databases over a restore of the shared one; and what
 * Vault proved about the contents (lib/vault_proof); the fixed-name copy
 * and the archive of the apps' files.
 */

#include "check.h"
#include "app_files.h"
#include "vault_proof.h"
#include "vault_file.h"

#include <CommonCrypto/CommonDigest.h>
#include <dirent.h>
#include <sys/stat.h>
#include <unistd.h>

/* A file being built. */
typedef struct {
    unsigned char bytes[4096];
    size_t        len;
    size_t        header;            /* the header's length                 */
} sample;

/*
 * put — append bytes.
 *
 * Inputs:
 *   s        — the file
 *   bytes, n — what to append; NULL for zeros
 */
static void
put(sample *s, const void *bytes, size_t n)
{
    if (bytes != NULL) {
        memcpy(s->bytes + s->len, bytes, n);
    } else {
        memset(s->bytes + s->len, 0, n);
    }
    s->len += n;
}

/*
 * put_field — append a header field.
 *
 * Inputs:
 *   s     — the file
 *   width — bytes of its length: 2 before KDBX 4, else 4
 *   id    — its kind
 *   bytes — its content; NULL for zeros
 *   n     — the content's length
 */
static void
put_field(sample *s, size_t width, unsigned char id, const void *bytes, size_t n)
{
    unsigned char head[5] = { id, (unsigned char)n, 0, 0, 0 };
    put(s, head, 1 + width);
    put(s, bytes, n);
}

static const unsigned char aes[16] = {
    0x31, 0xC1, 0xF2, 0xE6, 0xBF, 0x71, 0x43, 0x50, 0xBE, 0x58, 0x05, 0x21, 0x6A, 0xFC, 0x5A, 0xFF
};

/*
 * build_4 — a whole KDBX 4 file: AES-256, Argon2id at 64 MiB and 30
 * passes, one encrypted block and the end mark.
 *
 * Inputs:
 *   s      — receives it
 *   filler — the byte its encrypted block repeats, so files can differ
 */
static void
build_4(sample *s, unsigned char filler)
{
    static const unsigned char kdf[] = {
        0x00, 0x01,
        0x42, 5, 0, 0, 0, '$', 'U', 'U', 'I', 'D', 16, 0, 0, 0,
        0x9E, 0x29, 0x8B, 0x19, 0x56, 0xDB, 0x47, 0x73, 0xB2, 0x3D, 0xFC, 0x3E, 0xC6, 0xF0, 0xA1, 0xE6,
        0x05, 1, 0, 0, 0, 'M', 8, 0, 0, 0, 0, 0, 0, 4, 0, 0, 0, 0,
        0x05, 1, 0, 0, 0, 'I', 8, 0, 0, 0, 30, 0, 0, 0, 0, 0, 0, 0,
        0x00
    };
    static const unsigned char start[] = { 3, 0xD9, 0xA2, 0x9A, 0x67, 0xFB, 0x4B, 0xB5, 0, 0, 4, 0 };
    static const unsigned char size[]  = { 64, 0, 0, 0 };
    unsigned char              block[64];
    unsigned char              digest[CC_SHA256_DIGEST_LENGTH];
    memset(s, 0, sizeof *s);
    memset(block, filler, sizeof block);
    put(s, start, sizeof start);
    put_field(s, 4, 2, aes, sizeof aes);
    put_field(s, 4, 3, NULL, 4);
    put_field(s, 4, 4, NULL, 32);
    put_field(s, 4, 7, NULL, 16);
    put_field(s, 4, 11, kdf, sizeof kdf);
    put_field(s, 4, 0, "\r\n\r\n", 4);
    s->header = s->len;
    CC_SHA256(s->bytes, (CC_LONG)s->len, digest);
    put(s, digest, sizeof digest);
    put(s, NULL, 32);                /* the header's HMAC                   */
    put(s, NULL, 32);                /* the block's HMAC, length and data   */
    put(s, size, sizeof size);
    put(s, block, sizeof block);
    put(s, NULL, 32 + 4);            /* the end mark                        */
}

/*
 * verdict — vault_bytes_check's answer alone.
 *
 * Inputs:
 *   bytes, len — the content
 *
 * Output: the answer; 99 when the finding and the answer disagree.
 */
static int
verdict(const unsigned char *bytes, size_t len)
{
    char *detail = NULL;
    int   rc     = vault_bytes_check(bytes, len, NULL, &detail);
    bool  agree  = (rc == 0) == (detail == NULL);
    free(detail);
    return agree ? rc : 99;
}

/*
 * test_check — the structure check.
 */
static void
test_check(void)
{
    sample s;
    char  *format = NULL;
    char  *detail = NULL;
    build_4(&s, 'a');
    check(vault_bytes_check(s.bytes, s.len, &format, &detail) == 0 && detail == NULL, "kdbx 4: a whole file passes");
    check(format != NULL && strcmp(format, "KDBX 4.0, AES-256, Argon2id (64 MiB, 30 passes)") == 0,
          "kdbx 4: its format in words");
    free(format);

    bool cuts = true;
    for (size_t n = 0; n < s.len; n++) {
        cuts = cuts && verdict(s.bytes, n) == (n < 8 ? -1 : 1);
    }
    check(cuts, "kdbx 4: cut short anywhere, it is damaged");
    bool flips = true;
    for (size_t i = 0; i < s.header + CC_SHA256_DIGEST_LENGTH; i++) {
        s.bytes[i] ^= 0x10;
        flips = flips && verdict(s.bytes, s.len) != 0;
        s.bytes[i] ^= 0x10;
    }
    check(flips, "kdbx 4: any changed byte of the header is found");
    put(&s, NULL, 1);
    check(verdict(s.bytes, s.len) == 1, "kdbx 4: something after the end is found");

    unsigned char kdb[124 + 32] = { 3, 0xD9, 0xA2, 0x9A, 0x65, 0xFB, 0x4B, 0xB5, 3 };
    check(verdict(kdb, sizeof kdb) == 0 && verdict(kdb, sizeof kdb - 1) == 1 && verdict(kdb, 124) == 1,
          "keepass 1: whole blocks pass, a part of one or none does not");
    s.bytes[10] = 5;
    check(verdict(s.bytes, s.len) == -1, "kdbx 5: a version this build does not know is not judged");
    check(verdict((const unsigned char *)"SQLite format 3", 16) == -1, "another file: not judged");
}

/*
 * store — write a sample to a file.
 *
 * Inputs:
 *   path — the file
 *   s    — the content
 *   len  — how much of it
 *
 * Output: true when written.
 */
static bool
store(const char *path, const sample *s, size_t len)
{
    FILE *f = fopen(path, "wb");
    return f != NULL && fwrite(s->bytes, 1, len, f) == len && fclose(f) == 0;
}

/*
 * holds — whether a file is exactly a sample.
 *
 * Inputs:
 *   path — the file
 *   s    — the content
 *
 * Output: true when it is.
 */
static bool
holds(const char *path, const sample *s)
{
    unsigned char have[sizeof s->bytes];
    FILE         *f = fopen(path, "rb");
    size_t        n = f != NULL ? fread(have, 1, sizeof have, f) : 0;
    if (f != NULL) {
        fclose(f);
    }
    return n == s->len && memcmp(have, s->bytes, n) == 0;
}

/*
 * find — how many names in a folder start with a prefix, and the last of
 * them by name.
 *
 * Inputs:
 *   dir    — the folder
 *   prefix — the prefix
 *   path   — receives the last one's path, 1200 bytes
 *
 * Output: the count.
 */
static int
find(const char *dir, const char *prefix, char *path)
{
    DIR           *d = opendir(dir);
    struct dirent *e;
    int            n = 0;
    char           last[NAME_MAX + 1] = "";
    while (d != NULL && (e = readdir(d)) != NULL) {
        if (strncmp(e->d_name, prefix, strlen(prefix)) == 0) {
            n++;
            if (strcmp(e->d_name, last) > 0) {
                snprintf(last, sizeof last, "%s", e->d_name);
            }
        }
    }
    if (d != NULL) {
        closedir(d);
    }
    snprintf(path, 1200, "%s/%s", dir, last);
    return n;
}

/*
 * test_backup — the series, on a file beside the scratch database.
 *
 * Inputs:
 *   db    — the shared database's connection
 *   path  — the shared database
 *   vault — the KeePass file
 */
static void
test_backup(shared_db *db, const char *path, const char *vault)
{
    sample s;
    char   last[1200];
    char  *message = NULL;
    char  *dir     = shared_db_backup_dir(db, NULL);
    check(dir != NULL && strstr(dir, "/" SHARED_DB_BACKUP_DIR_NAME) != NULL, "backup: the one backup folder");
    build_4(&s, 'a');
    check(store(vault, &s, s.len), "backup: the file is there");
    check(cdb_backup_run(cdb_vault, path, vault, true, &message) == cdb_backup_made && message != NULL &&
          strncmp(message, "Backed up to Master-", 20) == 0, "backup: the first pass copies it, under its own name");
    free(message);
    struct stat st;
    check(find(dir, "Master-", last) == 1 && holds(last, &s) && stat(last, &st) == 0 && (st.st_mode & 0777) == 0600,
          "backup: byte for byte, readable by its owner alone");
    check(cdb_backup_run(cdb_vault, path, vault, true, NULL) == cdb_backup_none, "backup: none is due yet");

    check(shared_settings_set(db, "vault_backup_last_at", "1000", NULL) == 0 &&
          cdb_backup_run(cdb_vault, path, vault, true, NULL) == cdb_backup_none && find(dir, "Master-", last) == 1,
          "backup: a due pass over an unchanged file makes no copy");
    char *text = cdb_last_backup_words(db, cdb_vault, time(NULL));
    check(strstr(text, "unchanged as of") != NULL, "backup: and the window can say so");
    free(text);
    shared_settings_set(db, "vault_backup_last_at", NULL, NULL);
    text = cdb_last_backup_words(db, cdb_vault, time(NULL));
    check(strncmp(text, "Already backed up; unchanged as of ", 35) == 0,
          "backup: a file chosen again that matches an old backup is not called never backed up");
    free(text);

    sample cut;
    build_4(&cut, 'b');
    check(store(vault, &cut, cut.len - 40) && cdb_policy_store(db, SHARED_SETTING_BACKUP_KEEP, 1, NULL) == 0 &&
          cdb_backup_run(cdb_vault, path, vault, false, NULL) == cdb_backup_failed &&
          find(dir, "Master-", last) == 1 && holds(last, &s), "backup: a damaged file replaces no good backup");

    char other[1200];
    snprintf(other, sizeof other, "%s/Other-20260101-000000Z.kdbx", dir);
    sleep(1);                        /* a name of its own                   */
    check(store(other, &s, s.len) && store(vault, &cut, cut.len) &&
          cdb_backup_run(cdb_vault, path, vault, false, NULL) == cdb_backup_made && find(dir, "Master-", last) == 1 &&
          holds(last, &cut) && access(other, F_OK) == 0, "backup: retention prunes this file's backups alone");
    check(cdb_backup_time(db, cdb_shared, SHARED_SETTING_BACKUP_LAST_AT) == 0,
          "backup: the shared database's times are its own");

    /* One cadence: no pass between, one after the shared database's.       */
    char soon[32];
    snprintf(soon, sizeof soon, "%lld", (long long)time(NULL) + 1);
    build_4(&s, 'c');
    sleep(1);
    check(store(vault, &s, s.len) && cdb_backup_run(cdb_vault, path, vault, true, NULL) == cdb_backup_none,
          "cadence: a change alone does not make a backup due");
    check(shared_settings_set(db, SHARED_SETTING_BACKUP_LAST_AT, soon, NULL) == 0 &&
          cdb_backup_run(cdb_vault, path, vault, true, NULL) == cdb_backup_made && find(dir, "Master-", last) == 1 &&
          holds(last, &s), "cadence: a backup of the shared database does, under the same retention");
    check(cdb_backup_run(cdb_vault, path, vault, true, NULL) == cdb_backup_none, "cadence: once");
    shared_settings_set(db, SHARED_SETTING_BACKUP_LAST_AT, NULL, NULL);
    sleep(1);
    check(store(vault, &cut, cut.len) && cdb_backup_run(cdb_vault, path, vault, false, NULL) == cdb_backup_made &&
          find(dir, "Master-", last) == 1 && holds(last, &cut), "cadence: Back Up Now needs neither");
    cdb_policy_store(db, SHARED_SETTING_BACKUP_KEEP, SHARED_BACKUP_KEEP_DEFAULT, NULL);
    free(dir);
}

/*
 * guard — a restore guard that answers what ctx says.
 *
 * Inputs:
 *   path — unused
 *   ctx  — an int: how many more times to allow it
 *   err  — receives a reason on refusal
 *
 * Output: 0, or -1 once the count has run out.
 */
static int
guard(const char *path, void *ctx, char **err)
{
    (void)path;
    int *allow = ctx;
    if ((*allow)-- > 0) {
        return 0;
    }
    *err = strdup("in use");
    return -1;
}

/*
 * test_restore — refused without a trace, then made.
 *
 * Inputs:
 *   db    — the shared database's connection
 *   vault — the KeePass file, holding the 'b' sample
 */
static void
test_restore(shared_db *db, const char *vault)
{
    sample now, then;
    char   backup[1200], last[1200];
    char  *message = NULL;
    char  *dir     = shared_db_backup_dir(db, NULL);
    int    allow   = 0;
    build_4(&now, 'b');
    build_4(&then, 'a');
    snprintf(backup, sizeof backup, "%s/chosen.kdbx", dir);
    check(store(backup, &then, then.len - 1), "restore: a damaged backup");
    check(vault_file_restore(vault, backup, dir, guard, &allow, &message) == -1 &&
          strcmp(message, "Restore failed: in use") == 0 && holds(vault, &now), "restore: refused while it is in use");
    free(message);
    allow = 9;
    check(vault_file_restore(vault, backup, dir, guard, &allow, NULL) == -1 && holds(vault, &now) &&
          find(dir, VAULT_RESTORE_ASIDE_PREFIX, last) == 0, "restore: a damaged backup is refused");
    store(backup, &then, then.len);
    allow = 1;                       /* an app is started in the middle     */
    check(vault_file_restore(vault, backup, dir, guard, &allow, NULL) == -1 && holds(vault, &now),
          "restore: refused at the last moment, the file is left alone");
    sleep(1);                        /* the kept copy's name is to the second */
    allow = 9;
    check(chmod(vault, 0640) == 0 && vault_file_restore(vault, backup, dir, guard, &allow, &message) == 0 &&
          holds(vault, &then) && strstr(message, VAULT_RESTORE_ASIDE_PREFIX) != NULL, "restore: made");
    free(message);
    struct stat st;
    check(find(dir, VAULT_RESTORE_ASIDE_PREFIX "Master-", last) == 2 && holds(last, &now) &&
          stat(vault, &st) == 0 && (st.st_mode & 0777) == 0640,
          "restore: the replaced file is kept, and its permissions carried over");
    char folder[1200];
    snprintf(folder, sizeof folder, "%.*s", (int)(strrchr(vault, '/') - vault), vault);
    check(find(folder, ".Master", last) == 0, "restore: no temporary file is left beside it");
    free(dir);
}

/*
 * prove — record what Vault would after opening a file.
 *
 * Inputs:
 *   path  — the file it opened
 *   s     — its content
 *   when  — the time
 *   sound — whether the contents were
 *
 * Output: true when recorded.
 */
static bool
prove(const char *path, const sample *s, int64_t when, bool sound)
{
    vault_proof proof = { .when = when, .sound = sound };
    vault_proof_fingerprint(s->bytes, s->len, proof.sha256);
    return vault_proof_add(&proof, path) == 0;
}

/*
 * summary_is — whether the check of a file comes out in given words.
 *
 * Inputs:
 *   path  — the file
 *   words — how the summary starts
 *   light — the light it should have
 *
 * Output: true when it does.
 */
static bool
summary_is(const char *path, const char *words, int light)
{
    cdb_health health  = { 0 };
    char      *summary = NULL;
    char      *detail  = NULL;
    vault_file_check(path, &health, NULL);
    int  got  = cdb_health_words(&health, false, time(NULL), &summary, &detail);
    bool same = got == light && strncmp(summary, words, strlen(words)) == 0;
    if (!same) {
        printf("  got %d: %s\n", got, summary);
    }
    free(summary);
    free(detail);
    cdb_health_clear(&health);
    return same;
}

/*
 * test_proof — what Vault proved: of the file, of an earlier content, of a
 * backup; contents found damaged neither copied nor restored; the newest
 * proved backup outliving the retention; the record's own limits.
 *
 * Inputs:
 *   db    — the shared database's connection
 *   path  — the shared database
 *   vault — the KeePass file
 */
static void
test_proof(shared_db *db, const char *path, const char *vault)
{
    sample      c, d, e;
    vault_proof proof;
    char        link[1200], real[PATH_MAX], backup[1200], last[1200];
    char       *dir  = shared_db_backup_dir(db, NULL);
    int64_t     then = 1700000000;
    build_4(&c, 'c');
    build_4(&d, 'd');
    build_4(&e, 'e');
    store(vault, &c, c.len);
    check(!vault_proof_find(NULL, NULL, &proof) && summary_is(vault, "Structure intact \xe2\x80\x94 checked", 1),
          "proof: with none, the structure alone is vouched for");
    snprintf(link, sizeof link, "%s.link", vault);
    unlink(link);
    check(realpath(vault, real) != NULL && symlink(vault, link) == 0 && prove(link, &c, then, true) &&
          vault_proof_find(NULL, real, &proof) && proof.when == then, "proof: recorded under the file's real path");
    check(summary_is(real, "Contents verified \xe2\x80\x94 ", 1), "proof: the same bytes are verified");

    store(vault, &d, d.len);
    check(summary_is(real, "Structure intact \xe2\x80\x94 changed since verified", 1),
          "proof: a changed file is not, and says so");
    snprintf(backup, sizeof backup, "%s/Master-20200101-000000Z.kdbx", dir);
    store(backup, &c, c.len);
    char *words = vault_backup_words(backup, time(NULL));
    check(strncmp(words, "Vault verified the contents", 27) == 0, "proof: it holds for a copy elsewhere");
    free(words);

    sleep(1);                        /* names of their own                  */
    check(cdb_policy_store(db, SHARED_SETTING_BACKUP_KEEP, 1, NULL) == 0 &&
          cdb_backup_run(cdb_vault, path, vault, false, NULL) == cdb_backup_made &&
          find(dir, "Master-", last) == 2 && access(backup, F_OK) == 0 && holds(last, &d),
          "proof: the newest verified backup is not pruned");
    sleep(1);
    check(prove(vault, &d, then + 1, true) && cdb_backup_run(cdb_vault, path, vault, false, NULL) == cdb_backup_made &&
          find(dir, "Master-", last) == 1 && access(backup, F_OK) != 0, "proof: until a newer one is");

    store(vault, &e, e.len);
    check(prove(vault, &e, then + 2, false) && summary_is(real, "Problems found", -1),
          "proof: contents Vault found damaged fail, their structure whole");
    check(cdb_backup_run(cdb_vault, path, vault, false, NULL) == cdb_backup_failed && find(dir, "Master-", last) == 1,
          "proof: and are not backed up");
    int allow = 9;
    store(backup, &e, e.len);
    check(vault_file_restore(vault, backup, dir, guard, &allow, NULL) == -1, "proof: nor restored");
    unlink(backup);
    check(prove(vault, &e, then + 3, true) && summary_is(real, "Contents verified", 1),
          "proof: a later finding replaces an earlier one");

    char *record = NULL;
    shared_settings_get(db, SHARED_SETTING_VAULT_PROOFS, &record, NULL);
    char *torn = cdb_words("not a proof\n%shalf a li", record);
    for (int i = 0; i < VAULT_PROOF_MAX; i++) {
        proof = (vault_proof){ .when = then + 10 + i, .sound = true };
        vault_proof_fingerprint(&i, sizeof i, proof.sha256);
        char *next = vault_proof_append(torn, &proof, real);
        free(torn);
        torn = next;
    }
    int lines = 0;
    for (const char *q = torn; (q = strchr(q, '\n')) != NULL; q++) {
        lines++;
    }
    char sha256[VAULT_PROOF_HEX_SIZE];
    vault_proof_fingerprint(d.bytes, d.len, sha256);
    check(lines == VAULT_PROOF_MAX && strstr(torn, "not a proof") == NULL && strstr(torn, "half") == NULL &&
          !vault_proof_search(torn, sha256, NULL, &proof) && vault_proof_search(torn, NULL, real, &proof) &&
          proof.when == then + 9 + VAULT_PROOF_MAX, "proof: the record is bounded, the newest kept, what is no proof dropped");
    free(torn);
    free(record);
    free(dir);
}

/*
 * test_copy — the copy under the file's own name: made with a pass, brought
 * up to date though no backup is due, one changed elsewhere set aside, none
 * of a damaged file, none where the live file is; one folder for both
 * databases' backups; and the archive of the apps' files.
 *
 * Inputs:
 *   db    — the shared database's connection
 *   path  — the shared database
 *   vault — the KeePass file
 */
static void
test_copy(shared_db *db, const char *path, const char *vault)
{
    sample f, g, h;
    char   dest[1100], copy[1200], last[1200], file[1200], command[2600];
    char  *err = NULL;
    build_4(&f, 'f');
    build_4(&g, 'g');
    build_4(&h, 'h');
    snprintf(dest, sizeof dest, "%.*s/one_place", (int)(strrchr(path, '/') - path), path);
    snprintf(copy, sizeof copy, "%s/Master.kdbx", dest);
    mkdir(dest, 0700);
    char *dir = shared_db_set_backup_dir(db, dest, NULL) == 0 ? shared_db_backup_dir(db, NULL) : NULL;
    check(dir != NULL && strcmp(dir, dest) == 0, "copy: the Vault backups go where the shared database's do");
    free(dir);
    store(vault, &f, f.len);
    check(cdb_backup_run(cdb_vault, path, vault, false, NULL) == cdb_backup_made && holds(copy, &f),
          "copy: made with a backup, under the file's own name");
    store(vault, &g, g.len);
    check(cdb_backup_run(cdb_vault, path, vault, true, NULL) == cdb_backup_none && holds(copy, &g) &&
          find(dest, "Master-", last) == 1 && find(dest, VAULT_COPY_ASIDE_PREFIX, last) == 0,
          "copy: current again though no backup is due");
    struct stat live, kept;
    check(stat(vault, &live) == 0 && stat(copy, &kept) == 0 && memcmp(&live.st_mtimespec, &kept.st_mtimespec,
          sizeof live.st_mtimespec) == 0 && chmod(vault, 0) == 0 && vault_copy_update(db, vault, &err) == 0 &&
          chmod(vault, 0600) == 0, "copy: has the file's time, and an unchanged file is not read again");
    store(copy, &h, h.len);
    store(vault, &f, f.len);
    check(cdb_backup_run(cdb_vault, path, vault, true, NULL) == cdb_backup_none && holds(copy, &f) &&
          find(dest, VAULT_COPY_ASIDE_PREFIX "Master-", last) == 1 && holds(last, &h),
          "copy: one changed elsewhere is set aside, not lost");
    store(vault, &g, g.len - 40);
    check(cdb_backup_run(cdb_vault, path, vault, true, NULL) == cdb_backup_made_with_problem && holds(copy, &f),
          "copy: a damaged file does not replace it");
    char *words = cdb_last_backup_words(db, cdb_vault, time(NULL));
    check(strstr(words, "the copy was not updated") != NULL, "copy: and the window says so");
    free(words);
    store(vault, &g, g.len);
    cdb_backup_run(cdb_vault, path, vault, true, NULL);
    words = cdb_last_backup_words(db, cdb_vault, time(NULL));
    check(holds(copy, &g) && strstr(words, "not updated") == NULL, "copy: until it is mended");
    free(words);
    check(vault_copy_update(db, copy, &err) == 0 && holds(copy, &g), "copy: a file that is its own copy is left alone");
    free(err);

    check(cdb_backup_run(cdb_shared, path, NULL, false, NULL) == cdb_backup_made &&
          find(dest, "hermit_files-", last) == 0, "files: no archive when the apps have none");
    snprintf(file, sizeof file, "%.*s/notes", (int)(strrchr(path, '/') - path), path);
    mkdir(file, 0700);
    strlcat(file, "/notes.lock", sizeof file);
    store(file, &f, 1);
    strlcpy(strrchr(file, '.'), ".ini", 5);
    store(file, &f, 4);
    char *message = NULL;
    sleep(1);                        /* a name of its own                   */
    check(cdb_backup_run(cdb_shared, path, NULL, false, &message) == cdb_backup_made &&
          strstr(message, "shared_data-") != NULL && find(dest, "hermit_files-", last) == 1,
          "files: archived with the shared database");
    free(message);
    snprintf(command, sizeof command, "test \"$(tar -tzf '%s' | tr '\\n' ' ')\" = 'notes/ notes/notes.ini preferences/ '", last);
    check(system(command) == 0, "files: Notes' settings are in it, a lock is not");
    check(cdb_kind_of_backup(last) == cdb_kind_files && cdb_kind_of_backup(copy) == cdb_kind_vault &&
          cdb_kind_of_backup(path) == cdb_kind_shared && cdb_kind_of_backup("/bin/ls") == cdb_kind_none &&
          cdb_kind_of_backup("/nonexistent") == cdb_kind_none, "files: a backup is told by what is in it");
    store(file, &g, 9);              /* the settings change, then go back   */
    message = NULL;
    struct stat back;
    check(app_files_restore(path, last, &message) == 0 && stat(file, &back) == 0 && back.st_size == 4,
          "files: put back");
    free(message);
    snprintf(command, sizeof command, "cd '%.*s' && test $(cat pre-restore-files-*/notes/notes.ini | wc -c) = 9 "
             "&& test ! -e pre-restore-files-*/unpacked", (int)(strrchr(path, '/') - path), path);
    check(system(command) == 0, "files: what was there is kept aside");
    sleep(1);
    message = NULL;
    check(app_files_restore(path, copy, &message) != 0 && strstr(message, "nothing was changed") != NULL &&
          stat(file, &back) == 0 && back.st_size == 4, "files: one that will not unpack changes nothing");
    free(message);
    shared_db_set_backup_dir(db, NULL, NULL);
}

/*
 * test_shared_restore — an older shared database restored: which file the
 * Vault database is, and its policy, stay as they are now.
 *
 * Inputs:
 *   db   — the shared database's connection; closed
 *   path — its file
 */
static void
test_shared_restore(shared_db *db, const char *path)
{
    char *backup = NULL;
    check(shared_settings_set(db, SHARED_SETTING_VAULT_PATH, "/then.kdbx", NULL) == 0 &&
          shared_db_backup(db, &backup, NULL) == 0 &&
          shared_settings_set(db, SHARED_SETTING_VAULT_PATH, "/now.kdbx", NULL) == 0 &&
          cdb_policy_store(db, SHARED_SETTING_BACKUP_KEEP, 7, NULL) == 0, "shared restore: a backup, then changes");
    shared_db_close(db);
    char *chosen = NULL;
    check(cdb_restore(path, backup, NULL) == 0 && (db = shared_db_open_existing(path, NULL)) != NULL &&
          shared_settings_get(db, SHARED_SETTING_VAULT_PATH, &chosen, NULL) == 1 && strcmp(chosen, "/now.kdbx") == 0 &&
          cdb_policy_value(db, SHARED_SETTING_BACKUP_KEEP) == 7,
          "shared restore: the Vault database is still looked after as now");
    free(chosen);
    free(backup);
    shared_db_close(db);
}

int
main(void)
{
    const char *path = check_sandbox();
    char        vault[1100];
    snprintf(vault, sizeof vault, "%.*s/Master.kdbx", (int)(strrchr(path, '/') - path), path);
    test_check();
    shared_db *db = cdb_open(path, NULL, NULL);
    check(db != NULL, "the shared database opens");
    if (db == NULL) {
        return check_result();
    }
    test_backup(db, path, vault);
    test_restore(db, vault);
    test_proof(db, path, vault);
    test_copy(db, path, vault);
    test_shared_restore(db, path);
    return check_result();
}
