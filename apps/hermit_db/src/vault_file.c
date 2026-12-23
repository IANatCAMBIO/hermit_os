/* ===========================================================================
 * vault_file.c — the Vault database from the outside (see vault_file.h)
 * =========================================================================== */

#include "vault_file.h"
#include "vault_proof.h"
#include "identity.h"

#include <CommonCrypto/CommonDigest.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

/* The largest file read: far past any password database, and a bound on
 * what one mistaken choice can load.                                       */
#define VAULT_FILE_MAX ((off_t)1024 * 1024 * 1024)

/* The two signatures every KeePass file starts with, little-endian.        */
#define KEEPASS_SIGNATURE   0x9AA2D903u
#define KEEPASS_KDB         0xB54BFB65u     /* KeePass 1                     */
#define KEEPASS_KDBX        0xB54BFB67u     /* KeePass 2                     */

/* A KeePass 1 header: signatures, flags, version, seeds, IV, counts, the
 * contents' hash and the key rounds.                                       */
#define KDB_HEADER_LEN      124
#define KDB_FLAG_TWOFISH    8u

#define CIPHER_BLOCK        16              /* AES and Twofish               */
#define UUID_LEN            16
#define HMAC_LEN            32

/* KDBX header field ids. */
enum {
    field_end = 0, field_cipher = 2, field_compression = 3, field_seed = 4,
    field_kdf_seed = 5, field_kdf_rounds = 6, field_iv = 7, field_stream_key = 8,
    field_start_bytes = 9, field_stream_id = 10, field_kdf = 11, field_public_data = 12,
    field_count
};

/* Which fields a file must have, as a set of 1 << id. */
#define REQUIRED_3 (1u << field_cipher | 1u << field_compression | 1u << field_seed | \
                    1u << field_kdf_seed | 1u << field_kdf_rounds | 1u << field_iv | \
                    1u << field_start_bytes)
#define REQUIRED_4 (1u << field_cipher | 1u << field_compression | 1u << field_seed | \
                    1u << field_iv | 1u << field_kdf)

/* An algorithm's identifier in a header, and its name. */
typedef struct {
    unsigned char uuid[UUID_LEN];
    const char   *name;
} algorithm;

static const algorithm ciphers[] = {
    { { 0x31, 0xC1, 0xF2, 0xE6, 0xBF, 0x71, 0x43, 0x50, 0xBE, 0x58, 0x05, 0x21, 0x6A, 0xFC, 0x5A, 0xFF }, "AES-256" },
    { { 0xD6, 0x03, 0x8A, 0x2B, 0x8B, 0x6F, 0x4C, 0xB5, 0xA5, 0x24, 0x33, 0x9A, 0x31, 0xDB, 0xB5, 0x9A }, "ChaCha20" },
    { { 0xAD, 0x68, 0xF2, 0x9F, 0x57, 0x6F, 0x4B, 0xB9, 0xA3, 0x6A, 0xD4, 0x7A, 0xF9, 0x65, 0x34, 0x6C }, "Twofish" },
};

static const algorithm kdfs[] = {
    { { 0x9E, 0x29, 0x8B, 0x19, 0x56, 0xDB, 0x47, 0x73, 0xB2, 0x3D, 0xFC, 0x3E, 0xC6, 0xF0, 0xA1, 0xE6 }, "Argon2id" },
    { { 0xEF, 0x63, 0x6D, 0xDF, 0x8C, 0x29, 0x44, 0x4B, 0x91, 0xF7, 0xA9, 0xA4, 0x03, 0xE3, 0x0A, 0x0C }, "Argon2d" },
    { { 0xC9, 0xD9, 0xF3, 0x9A, 0x62, 0x8A, 0x44, 0x60, 0xBF, 0x74, 0x0D, 0x08, 0xC1, 0x8A, 0x4F, 0xEA }, "AES-KDF" },
};

#define COUNT_OF(a) (sizeof (a) / sizeof *(a))

/* A verdict's tooltip when the structure is whole: the contents known to be
 * damaged, and not proved either way. */
#define DETAIL_DAMAGED \
    "The file is complete, but Vault, which has the key, found its contents damaged.  Restore a backup " \
    "it verified."
#define DETAIL_WHOLE \
    "The file is complete: its header is sound and nothing is cut off or added.  Its contents are " \
    "encrypted, so damage inside them shows only when Vault unlocks the file, which verifies all of it."

/* ── Reading bytes ───────────────────────────────────────────────────────── */

/* What is left to read of a piece of the file. */
typedef struct {
    const unsigned char *p;
    size_t               left;
} cursor;

/*
 * take — the next `n` bytes, moving past them.
 *
 * Inputs:
 *   c — the cursor
 *   n — how many
 *
 * Output: the bytes (borrowed), or NULL, nothing consumed, when fewer are left.
 */
static const unsigned char *
take(cursor *c, size_t n)
{
    if (c->left < n) {
        return NULL;
    }
    const unsigned char *at = c->p;
    c->p    += n;
    c->left -= n;
    return at;
}

/*
 * little — a little-endian unsigned integer.
 *
 * Inputs:
 *   p — its bytes
 *   n — how many, at most 8
 *
 * Output: the value.
 */
static uint64_t
little(const unsigned char *p, size_t n)
{
    uint64_t v = 0;
    while (n > 0) {
        v = v << 8 | p[--n];
    }
    return v;
}

/*
 * algorithm_name — the name of a UUID in one of the tables.
 *
 * Inputs:
 *   table, count — ciphers or kdfs
 *   uuid         — UUID_LEN bytes
 *
 * Output: the name, or NULL for one not in the table.
 */
static const char *
algorithm_name(const algorithm *table, size_t count, const unsigned char *uuid)
{
    for (size_t i = 0; i < count; i++) {
        if (memcmp(table[i].uuid, uuid, UUID_LEN) == 0) {
            return table[i].name;
        }
    }
    return NULL;
}

/* ── The KDBX header ─────────────────────────────────────────────────────── */

/* What the header said, gathered as its fields are walked. */
typedef struct {
    unsigned    seen;                /* 1 << id of every field met          */
    const char *cipher;              /* a name from the tables, or NULL     */
    const char *kdf;
    uint64_t    kdf_memory;          /* Argon2's bytes and passes, 0 = unsaid */
    uint64_t    kdf_passes;
} kdbx_header;

/*
 * read_kdf — KDBX 4's key derivation parameters: a version, then typed
 * name/value entries up to a zero byte.
 *
 * Inputs:
 *   c — the field's content
 *   h — receives the function's name and cost
 *
 * Output: true when the entries are well formed and end where the field does.
 */
static bool
read_kdf(cursor c, kdbx_header *h)
{
    if (take(&c, 2) == NULL) {       /* the dictionary's version            */
        return false;
    }
    const unsigned char *type;
    while ((type = take(&c, 1)) != NULL && *type != 0) {
        const unsigned char *n    = take(&c, 4);
        size_t               klen = n != NULL ? (size_t)little(n, 4) : 0;
        const unsigned char *key  = n != NULL ? take(&c, klen) : NULL;
        const unsigned char *m    = key != NULL ? take(&c, 4) : NULL;
        size_t               vlen = m != NULL ? (size_t)little(m, 4) : 0;
        const unsigned char *val  = m != NULL ? take(&c, vlen) : NULL;
        if (val == NULL) {
            return false;
        }
        if (klen == 5 && memcmp(key, "$UUID", 5) == 0 && vlen == UUID_LEN) {
            h->kdf = algorithm_name(kdfs, COUNT_OF(kdfs), val);
        } else if (klen == 1 && vlen == 8 && key[0] == 'M') {
            h->kdf_memory = little(val, vlen);
        } else if (klen == 1 && vlen == 8 && key[0] == 'I') {
            h->kdf_passes = little(val, vlen);
        }
    }
    return type != NULL && c.left == 0;
}

/*
 * read_header — walk the header's fields up to and including the end mark.
 *
 * Inputs:
 *   c     — the file after its version; moved past the header
 *   major — the format's major version
 *   h     — receives what the fields say (zeroed by the caller)
 *
 * Output: NULL when every field is well formed and none is missing, else
 *         the malloc'd finding.
 */
static char *
read_header(cursor *c, unsigned major, kdbx_header *h)
{
    /* The length each field must have; 0 = any. */
    static const unsigned char exact[field_count] = {
        [field_cipher] = UUID_LEN, [field_compression] = 4, [field_seed] = 32, [field_kdf_seed] = 32,
        [field_kdf_rounds] = 8, [field_stream_key] = 32, [field_start_bytes] = 32, [field_stream_id] = 4,
    };
    size_t width = major >= 4 ? 4 : 2;   /* bytes of a field's length       */
    for (;;) {
        const unsigned char *id  = take(c, 1);
        const unsigned char *n   = id != NULL ? take(c, width) : NULL;
        size_t               len = n != NULL ? (size_t)little(n, width) : 0;
        const unsigned char *val = n != NULL ? take(c, len) : NULL;
        if (val == NULL) {
            return strdup("The file ends inside its header: it is cut short or its header is damaged.");
        }
        if (*id == field_end) {
            break;
        }
        if (*id >= field_count) {
            return cdb_words("The header has a field of an unknown kind (%d): it is damaged.", *id);
        }
        if (exact[*id] != 0 && len != exact[*id]) {
            return cdb_words("The header's field %d is %zu bytes long instead of %d: it is damaged.",
                             *id, len, exact[*id]);
        }
        h->seen |= 1u << *id;
        if (*id == field_cipher) {
            h->cipher = algorithm_name(ciphers, COUNT_OF(ciphers), val);
        } else if (*id == field_kdf_rounds) {
            h->kdf = "AES-KDF";      /* KDBX 3 knows no other               */
        } else if (*id == field_kdf && !read_kdf((cursor){ val, len }, h)) {
            return strdup("The header's key derivation settings are damaged.");
        }
    }
    unsigned required = major >= 4 ? REQUIRED_4 : REQUIRED_3;
    if ((h->seen & required) != required) {
        return strdup("The header lacks a field every KeePass file has: it is damaged.");
    }
    return NULL;
}

/*
 * format_words — the format as the window shows it.
 *
 * Inputs:
 *   major, minor — the version
 *   h            — the header
 *
 * Output: "KDBX 4.0, AES-256, Argon2id (64 MiB, 30 passes)", malloc'd.
 */
static char *
format_words(unsigned major, unsigned minor, const kdbx_header *h)
{
    const char *cipher = h->cipher != NULL ? h->cipher : "an unknown cipher";
    const char *kdf    = h->kdf != NULL ? h->kdf : "an unknown key derivation";
    if (h->kdf_memory == 0) {
        return cdb_words("KDBX %u.%u, %s, %s", major, minor, cipher, kdf);
    }
    bool mib = h->kdf_memory >= 1024 * 1024;
    return cdb_words("KDBX %u.%u, %s, %s (%llu %s, %llu pass%s)", major, minor, cipher, kdf,
                     (unsigned long long)(h->kdf_memory / (mib ? 1024 * 1024 : 1024)), mib ? "MiB" : "KiB",
                     (unsigned long long)h->kdf_passes, h->kdf_passes == 1 ? "" : "es");
}

/* ── The encrypted part ──────────────────────────────────────────────────── */

/*
 * check_blocks — KDBX 4 after its header: the header's SHA-256, its HMAC
 * (keyed; skipped), then blocks of HMAC, length and data, ending with an
 * empty one that is the end of the file.
 *
 * Inputs:
 *   c      — the file after its header
 *   header — the file's first byte
 *   len    — the header's length, signatures included
 *
 * Output: NULL when whole, else the malloc'd finding.
 */
static char *
check_blocks(cursor c, const unsigned char *header, size_t len)
{
    const unsigned char *stored = take(&c, CC_SHA256_DIGEST_LENGTH);
    if (stored == NULL || take(&c, HMAC_LEN) == NULL) {
        return strdup("The file is cut short: it ends right after its header.");
    }
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(header, (CC_LONG)len, digest);
    if (memcmp(stored, digest, sizeof digest) != 0) {
        return strdup("The header does not match its own checksum: it is damaged.");
    }
    for (size_t block = 0;; block++) {
        const unsigned char *n    = take(&c, HMAC_LEN) != NULL ? take(&c, 4) : NULL;
        size_t               size = n != NULL ? (size_t)little(n, 4) : 0;
        if (n == NULL || take(&c, size) == NULL) {
            return cdb_words("The file is cut short or damaged: its encrypted data breaks off in block %zu.",
                             block + 1);
        }
        if (size == 0) {
            break;
        }
    }
    return c.left == 0 ? NULL
         : cdb_words("%zu bytes follow the end of the database: something else was written into the file.", c.left);
}

/*
 * check_cipher_length — the older formats' encrypted part: whole cipher
 * blocks, and at least one.
 *
 * Inputs:
 *   len — its length in bytes
 *
 * Output: NULL when it can be whole, else the malloc'd finding.
 */
static char *
check_cipher_length(size_t len)
{
    return len > 0 && len % CIPHER_BLOCK == 0 ? NULL
         : strdup("The file is cut short or damaged: its encrypted data is not a whole number of blocks.");
}

/*
 * vault_bytes_check — see vault_file.h.
 */
int
vault_bytes_check(const unsigned char *bytes, size_t len, char **format, char **detail)
{
    if (format != NULL) {
        *format = NULL;
    }
    *detail = NULL;
    cursor               c   = { bytes, len };
    const unsigned char *sig = take(&c, 8);
    uint64_t             two = sig != NULL ? little(sig + 4, 4) : 0;
    if (sig == NULL || little(sig, 4) != KEEPASS_SIGNATURE || (two != KEEPASS_KDB && two != KEEPASS_KDBX)) {
        *detail = strdup(len == 0 ? "The file is empty."
                                  : "This is not a KeePass file: it does not start as one does.");
        return -1;
    }
    if (two == KEEPASS_KDB) {
        if (len < KDB_HEADER_LEN) {
            *detail = strdup("The file ends inside its header: it is cut short.");
            return 1;
        }
        if (format != NULL) {
            *format = cdb_words("KeePass 1 (.kdb), %s, AES-KDF",
                                little(bytes + 8, 4) & KDB_FLAG_TWOFISH ? "Twofish" : "AES-256");
        }
        *detail = check_cipher_length(len - KDB_HEADER_LEN);
        return *detail == NULL ? 0 : 1;
    }
    const unsigned char *version = take(&c, 4);
    if (version == NULL) {
        *detail = strdup("The file ends inside its header: it is cut short.");
        return 1;
    }
    unsigned minor = (unsigned)little(version, 2);
    unsigned major = (unsigned)little(version + 2, 2);
    if (major < 2 || major > 4) {
        *detail = cdb_words("This is KDBX version %u.%u, which this version of " CDB_APP_NAME
                            " cannot check.", major, minor);
        return -1;
    }
    kdbx_header h = { 0 };
    *detail = read_header(&c, major, &h);
    if (*detail != NULL) {
        return 1;
    }
    if (format != NULL) {
        *format = format_words(major, minor, &h);
    }
    *detail = major >= 4 ? check_blocks(c, bytes, (size_t)(c.p - bytes)) : check_cipher_length(c.left);
    return *detail == NULL ? 0 : 1;
}

/* ── Files ───────────────────────────────────────────────────────────────── */

/* A file read whole. */
typedef struct {
    unsigned char *bytes;            /* free() it                           */
    size_t         len;
    mode_t         mode;             /* its permission bits                 */
} file_bytes;

/*
 * read_whole — a file's content through one descriptor.
 *
 * Inputs:
 *   path — the file
 *   out  — receives the content (its bytes NULL on failure)
 *   err  — receives the reason on failure
 *
 * Output: 0 on success, -1 with errno set on failure (ENOENT: no such file).
 */
static int
read_whole(const char *path, file_bytes *out, char **err)
{
    memset(out, 0, sizeof *out);
    struct stat st;
    int         fd = open(path, O_RDONLY | O_CLOEXEC);
    int         e  = 0;              /* why it failed                       */
    if (fd < 0 || fstat(fd, &st) != 0) {
        e = errno;
    } else if (!S_ISREG(st.st_mode)) {
        e = EINVAL;
    } else if (st.st_size > VAULT_FILE_MAX) {
        e = EFBIG;
    } else if ((out->bytes = malloc((size_t)st.st_size + 1)) == NULL) {
        e = ENOMEM;
    }
    while (e == 0 && out->len < (size_t)st.st_size) {
        ssize_t n = read(fd, out->bytes + out->len, (size_t)st.st_size - out->len);
        if (n < 0 && errno != EINTR) {
            e = errno;
        } else if (n == 0) {
            break;                   /* cut while it was read: the check sees it */
        } else if (n > 0) {
            out->len += (size_t)n;
        }
    }
    if (fd >= 0) {
        close(fd);
    }
    if (e != 0) {
        free(out->bytes);
        out->bytes = NULL;
        *err  = cdb_words("cannot read %s: %s", path, strerror(e));
        errno = e;
        return -1;
    }
    out->mode = st.st_mode & 0777;
    return 0;
}

/*
 * same_content — does a file hold exactly these bytes?
 *
 * Inputs:
 *   path — the file
 *   want — the bytes
 *
 * Output: true when it does; false also when it cannot be read.
 */
static bool
same_content(const char *path, const file_bytes *want)
{
    file_bytes have;
    char      *why = NULL;           /* unused: "no" is the whole answer    */
    bool same = read_whole(path, &have, &why) == 0 && have.len == want->len &&
                memcmp(have.bytes, want->bytes, want->len) == 0;
    free(have.bytes);
    free(why);
    return same;
}

/*
 * write_new — write bytes to a file that does not exist, onto the disk,
 * and read them back.
 *
 * Inputs:
 *   path    — the new file; removed again on failure
 *   content — the bytes
 *   mode    — its permission bits
 *   err     — receives the reason on failure
 *
 * Output: 0 on success, -1 on failure.
 */
static int
write_new(const char *path, const file_bytes *content, mode_t mode, char **err)
{
    int fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0600);
    if (fd < 0) {
        *err = cdb_words("cannot create %s: %s", path, strerror(errno));
        return -1;
    }
    size_t done = 0;
    int    e    = 0;                 /* why it failed                       */
    while (e == 0 && done < content->len) {
        ssize_t n = write(fd, content->bytes + done, content->len - done);
        if (n > 0) {
            done += (size_t)n;
        } else if (n == 0 || errno != EINTR) {
            e = n == 0 ? EIO : errno;
        }
    }
    if (e == 0 && (fchmod(fd, mode) != 0 || fsync(fd) != 0)) {
        e = errno;
    }
    if (close(fd) != 0 && e == 0) {
        e = errno;
    }
    if (e == 0 && same_content(path, content)) {
        return 0;
    }
    *err = e != 0 ? cdb_words("cannot write %s: %s", path, strerror(e))
                  : cdb_words("%s does not read back as it was written", path);
    unlink(path);
    return -1;
}

/*
 * content_proof — what Vault proved about a file's content.
 *
 * Inputs:
 *   file — the content
 *   out  — receives the newest proof of it, at any path: a backup is the
 *          same bytes as the file it was made from
 *
 * Output: true when there is one.
 */
static bool
content_proof(const file_bytes *file, vault_proof *out)
{
    char sha256[VAULT_PROOF_HEX_SIZE];
    vault_proof_fingerprint(file->bytes, file->len, sha256);
    return vault_proof_find(sha256, NULL, out);
}

/*
 * sound_check — is a file whole, and not one whose contents Vault found
 * damaged?
 *
 * Inputs:
 *   file   — the content
 *   format — as vault_bytes_check's
 *   detail — receives the finding; NULL when there is none
 *   proof  — receives what Vault proved; `when` is 0 for nothing
 *
 * Output: vault_bytes_check's.
 */
static int
sound_check(const file_bytes *file, char **format, char **detail, vault_proof *proof)
{
    int rc = vault_bytes_check(file->bytes, file->len, format, detail);
    *proof = (vault_proof){ .when = 0 };
    if (rc == 0 && content_proof(file, proof) && !proof->sound) {
        *detail = strdup(DETAIL_DAMAGED);
        rc      = 1;
    }
    return rc;
}

/*
 * vault_file_check — see vault_file.h.
 */
void
vault_file_check(const char *path, cdb_health *out, char **format)
{
    cdb_health_clear(out);
    if (format != NULL) {
        *format = NULL;
    }
    file_bytes  file;
    vault_proof proof = { .when = 0 };
    int         rc    = read_whole(path, &file, &out->detail);
    if (rc == 0) {
        rc = sound_check(&file, format, &out->detail, &proof);
        free(file.bytes);
    }
    out->ok     = rc == 0;
    out->ran    = rc >= 0;
    out->sealed = true;
    out->when   = (int64_t)time(NULL);
    if (rc == 0) {
        out->detail    = strdup(DETAIL_WHOLE);
        out->proved_at = proof.when;
        if (proof.when == 0 && vault_proof_find(NULL, path, &proof) && proof.sound) {
            out->outdated_at = proof.when;
        }
    }
}

/* ── Backups ─────────────────────────────────────────────────────────────── */

/*
 * copy_vault — the series' copy (shared_backup_series): the file read
 * once, checked, and written byte for byte.
 *
 * Inputs:
 *   dest   — the file to write
 *   newest — the newest backup, or NULL
 *   ctx    — the Vault database's path
 *   err    — receives the reason on failure
 *
 * Output: 0 when copied, 1 when `newest` is the same, -1 on failure.
 */
static int
copy_vault(const char *dest, const char *newest, void *ctx, char **err)
{
    file_bytes file;
    if (read_whole(ctx, &file, err) != 0) {
        return -1;
    }
    char       *finding = NULL;
    vault_proof proof;
    int         rc      = 0;
    if (sound_check(&file, NULL, &finding, &proof) != 0) {
        *err = cdb_words("the Vault database was not copied, so the good backups stay: %s", finding);
        rc   = -1;
    } else if (newest != NULL && same_content(newest, &file)) {
        rc = 1;
    } else {
        rc = write_new(dest, &file, 0600, err);
    }
    free(finding);
    free(file.bytes);
    return rc;
}

/*
 * proved_backup — whether Vault proved a backup's contents sound
 * (shared_backup_series' good).
 *
 * Inputs:
 *   path — the backup
 *   ctx  — unused
 *
 * Output: 1 when it did, else 0.
 */
static int
proved_backup(const char *path, void *ctx)
{
    (void)ctx;
    file_bytes  file;
    vault_proof proof;
    char       *err = NULL;
    if (read_whole(path, &file, &err) != 0) {
        free(err);
        return 0;
    }
    bool good = content_proof(&file, &proof) && proof.sound;
    free(file.bytes);
    return good;
}

/*
 * vault_backup_words — see vault_file.h.
 */
char *
vault_backup_words(const char *path, int64_t now)
{
    file_bytes  file;
    vault_proof proof;
    char       *err = NULL;
    if (read_whole(path, &file, &err) != 0) {
        free(err);
        return strdup("This copy cannot be read.");
    }
    bool known = content_proof(&file, &proof);
    free(file.bytes);
    if (!known) {
        return strdup("Vault has not verified the contents of this copy.");
    }
    char *at    = cdb_stamp(proof.when, now);
    char *words = cdb_words(proof.sound ? "Vault verified the contents of this copy: %s."
                                        : "Vault found the contents of this copy damaged: %s.", at);
    free(at);
    return words;
}

/*
 * vault_series_init — see vault_file.h.
 */
void
vault_series_init(vault_series *vs, const char *path)
{
    const char *slash = path != NULL ? strrchr(path, '/') : NULL;
    const char *name  = slash != NULL ? slash + 1 : "";
    const char *dot   = strrchr(name, '.');
    size_t      stem  = dot != NULL ? (size_t)(dot - name) : strlen(name);
    snprintf(vs->prefix, sizeof vs->prefix, "%.*s-", (int)stem, name);
    snprintf(vs->suffix, sizeof vs->suffix, "%s", dot != NULL ? dot : "");
    vs->series = (shared_backup_series){
        .key_prefix  = SHARED_VAULT_KEY_PREFIX,
        .name_prefix = vs->prefix,
        .name_suffix = vs->suffix,
        .live_path   = path,
        .copy        = copy_vault,
        .good        = proved_backup,
        .ctx         = (void *)path,
    };
}

/* ── The copy a phone reads ──────────────────────────────────────────────── */

/*
 * aside_path — where a file set aside goes: a prefix and a backup's name
 * for now.
 *
 * Inputs:
 *   dir    — the backup folder
 *   prefix — VAULT_RESTORE_ASIDE_PREFIX or VAULT_COPY_ASIDE_PREFIX
 *   path   — the Vault database, for its name
 *
 * Output: the path (free it).
 */
static char *
aside_path(const char *dir, const char *prefix, const char *path)
{
    vault_series vs;
    time_t       now = time(NULL);
    struct tm    tm;
    char         stamp[32] = "";
    vault_series_init(&vs, path);
    if (gmtime_r(&now, &tm) != NULL) {
        strftime(stamp, sizeof stamp, "%Y%m%d-%H%M%SZ", &tm);
    }
    return cdb_words("%s/%s%s%s%s", dir, prefix, vs.prefix, stamp, vs.suffix);
}

/*
 * copy_make_room — see that nothing of anybody else's is at the fixed-name
 * copy's path.
 *
 * Inputs:
 *   copy — the copy's path
 *   path — the Vault database, for its name
 *   dir  — the backup folder
 *   last — the SHA-256 of the copy last put there, or NULL
 *   err  — receives the reason on failure
 *
 * Output: 0 when it may be written over, -1 on failure.
 */
static int
copy_make_room(const char *copy, const char *path, const char *dir, const char *last, char **err)
{
    file_bytes there;
    char       sha256[VAULT_PROOF_HEX_SIZE];
    if (read_whole(copy, &there, err) != 0) {
        if (errno != ENOENT) {
            return -1;
        }
        free(*err);
        *err = NULL;
        return 0;
    }
    vault_proof_fingerprint(there.bytes, there.len, sha256);
    free(there.bytes);
    if (last != NULL && strcmp(sha256, last) == 0) {
        return 0;
    }
    char *aside = aside_path(dir, VAULT_COPY_ASIDE_PREFIX, path);
    int   rc    = renamex_np(copy, aside, RENAME_EXCL);
    if (rc != 0) {
        *err = cdb_words("cannot set aside the changed copy %s: %s", copy, strerror(errno));
    }
    free(aside);
    return rc;
}

/*
 * same_time — were two files last changed at the same instant?
 *
 * Inputs:
 *   a, b — what stat said of them
 *
 * Output: true when they were.
 */
static bool
same_time(const struct stat *a, const struct stat *b)
{
    return a->st_mtimespec.tv_sec == b->st_mtimespec.tv_sec && a->st_mtimespec.tv_nsec == b->st_mtimespec.tv_nsec;
}

/*
 * take_time — give the copy the time its original had before it was read,
 * by which the next pass knows it is current.  A failure only means that
 * pass reads the file again.
 *
 * Inputs:
 *   copy — the copy
 *   live — what stat said of the original before it was read
 */
static void
take_time(const char *copy, const struct stat *live)
{
    struct timespec times[2] = { { .tv_nsec = UTIME_OMIT }, live->st_mtimespec };
    utimensat(AT_FDCWD, copy, times, 0);
}

/*
 * vault_copy_update — see vault_file.h.
 */
int
vault_copy_update(shared_db *db, const char *path, char **err)
{
    file_bytes  file;
    vault_proof proof;
    char        sha256[VAULT_PROOF_HEX_SIZE];
    char       *last  = NULL;        /* the copy last put there             */
    char       *found = NULL;        /* why the file is not copied          */
    char       *dir   = shared_db_backup_dir(db, err);
    if (dir == NULL) {
        return -1;
    }
    char       *copy = cdb_words("%s/%s", dir, strrchr(path, '/') + 1);
    char       *tmp  = cdb_words("%s/.%s.new-%d", dir, strrchr(path, '/') + 1, (int)getpid());
    struct stat live, there;
    bool        known   = stat(path, &live) == 0;
    bool        present = stat(copy, &there) == 0;
    int         rc      = 0;
    if (known && present && live.st_dev == there.st_dev && live.st_ino == there.st_ino) {
        goto done;                   /* the backup folder is its own folder */
    }
    if (known && present && live.st_size == there.st_size && same_time(&live, &there)) {
        goto done;                   /* unchanged since it was copied: not even read */
    }
    if (read_whole(path, &file, err) != 0) {
        rc = -1;
        goto done;
    }
    vault_proof_fingerprint(file.bytes, file.len, sha256);
    shared_settings_get(db, SHARED_SETTING_VAULT_COPY, &last, NULL);
    if (present && last != NULL && strcmp(last, sha256) == 0 && there.st_size == (off_t)file.len) {
        if (known) {                 /* current: the next pass need not read it */
            take_time(copy, &live);
        }
    } else if (sound_check(&file, NULL, &found, &proof) != 0) {
        *err = cdb_words("the copy was not updated: %s", found);
        rc   = -1;
    } else if (write_new(tmp, &file, 0600, err) != 0) {
        rc = -1;
    } else if (copy_make_room(copy, path, dir, last, err) != 0) {
        rc = -1;
    } else if (rename(tmp, copy) != 0) {
        *err = cdb_words("cannot write %s: %s", copy, strerror(errno));
        rc   = -1;
    } else {
        if (known) {
            take_time(copy, &live);
        }
        rc = shared_settings_set(db, SHARED_SETTING_VAULT_COPY, sha256, err) == 0 ? 1 : -1;
    }
    if (rc < 0) {
        unlink(tmp);
    }
    free(file.bytes);
done:
    free(found);
    free(last);
    free(tmp);
    free(copy);
    free(dir);
    return rc;
}

/* ── Restore ─────────────────────────────────────────────────────────────── */

/*
 * put_in_place — write the restored content beside the Vault database and
 * rename it over it, once the file is still what was kept aside and nobody
 * has opened it meanwhile.
 *
 * Inputs:
 *   path       — the Vault database
 *   content    — what to put there
 *   current    — what is there now; its bytes NULL when nothing is
 *   guard, ctx — as vault_file_restore's
 *   err        — receives the reason on failure
 *
 * Output: 0 when `path` holds `content`, -1 when it was left alone.
 */
static int
put_in_place(const char *path, const file_bytes *content, const file_bytes *current,
             shared_db_restore_guard guard, void *ctx, char **err)
{
    const char *slash = strrchr(path, '/');
    char       *tmp   = cdb_words("%.*s/.%s.restoring-%d", (int)(slash - path), path, slash + 1, (int)getpid());
    int         rc    = write_new(tmp, content, current->bytes != NULL ? current->mode : 0600, err);
    if (rc != 0) {
        free(tmp);
        return -1;
    }
    bool unmoved = current->bytes != NULL ? same_content(path, current) : access(path, F_OK) != 0;
    if (!unmoved) {
        *err = strdup("the Vault database changed while it was being restored, so it was left alone; try again");
        rc   = -1;
    } else if (guard(path, ctx, err) != 0) {
        rc = -1;
    } else if (rename(tmp, path) != 0) {
        *err = cdb_words("cannot replace %s: %s", path, strerror(errno));
        rc   = -1;
    }
    if (rc != 0) {
        unlink(tmp);
    }
    free(tmp);
    return rc;
}

/*
 * vault_file_restore — see vault_file.h.
 */
int
vault_file_restore(const char *path, const char *backup, const char *backup_dir,
                   shared_db_restore_guard guard, void *ctx, char **message)
{
    file_bytes  content = { 0 };     /* the backup                          */
    file_bytes  current = { 0 };     /* the file it replaces                */
    char       *aside   = NULL;      /* where that is kept                  */
    char       *err     = NULL;
    vault_proof proof;
    const char *name    = strrchr(backup, '/') != NULL ? strrchr(backup, '/') + 1 : backup;
    int         rc      = guard(path, ctx, &err) == 0 ? 0 : -1;
    if (rc == 0) {
        rc = read_whole(backup, &content, &err);
    }
    if (rc == 0 && sound_check(&content, NULL, &err, &proof) != 0) {
        rc = -1;
    }
    if (rc == 0 && read_whole(path, &current, &err) != 0) {
        if (errno == ENOENT) {       /* nothing to keep                     */
            free(err);
            err = NULL;
        } else {
            rc = -1;
        }
    }
    if (rc == 0 && current.bytes != NULL) {
        aside = aside_path(backup_dir, VAULT_RESTORE_ASIDE_PREFIX, path);
        rc    = write_new(aside, &current, 0600, &err);
    }
    if (rc == 0) {
        rc = put_in_place(path, &content, &current, guard, ctx, &err);
    }
    if (rc == 0) {
        cdb_take_message(message, aside != NULL
            ? cdb_words("Restored %s; the file it replaced is kept as %s", name, aside)
            : cdb_words("Restored %s", name));
    } else {
        cdb_take_message(message, cdb_words("Restore failed: %s", err != NULL ? err : "unknown error"));
    }
    free(aside);
    free(err);
    free(content.bytes);
    free(current.bytes);
    return rc;
}
