/*
 * vault_proof — what Vault has proved about its database's contents, for
 * Hermit OS Database Manager, which has no key and cannot prove it itself.
 *
 * A KDBX 4 file's contents carry checksums keyed with the master password.
 * Vault (apps/vault, contents_proof.m) checks them whenever it unlocks a
 * file, and after each save by reading the file back; it records here the
 * file's SHA-256, when, and whether the contents were sound.  The manager
 * (apps/hermit_db, vault_file.c) compares fingerprints: a file, or a
 * backup of it, with a recorded one holds exactly the bytes Vault proved.
 *
 * The record is one value in the shared database's shared_settings
 * (SHARED_SETTING_VAULT_PROOFS), a line per proof, the newest last:
 *
 *   <SHA-256, 64 hex digits> <unix time> sound|damaged <path>
 *
 * It holds no password, key or content.  It is a record, not a signature:
 * any program running as this user could write one.  Only Vault does.
 */

#ifndef VAULT_PROOF_H
#define VAULT_PROOF_H

#include <CommonCrypto/CommonDigest.h>
#include <limits.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "shared_db.h"

/* How many proofs are kept; the oldest go first.                            */
#define VAULT_PROOF_MAX 1000

/* A SHA-256 in hex, with its NUL.                                           */
#define VAULT_PROOF_HEX_SIZE (2 * CC_SHA256_DIGEST_LENGTH + 1)

/* One proof. */
typedef struct {
    char    sha256[VAULT_PROOF_HEX_SIZE];
    int64_t when;                    /* unix time Vault checked it          */
    bool    sound;                   /* false: Vault found it damaged       */
} vault_proof;

/*
 * vault_proof_hex — a digest in hex.
 *
 * Inputs:
 *   digest — the digest
 *   hex    — out: 64 lower-case digits
 */
static inline void
vault_proof_hex(const unsigned char digest[CC_SHA256_DIGEST_LENGTH], char hex[VAULT_PROOF_HEX_SIZE])
{
    for (size_t i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) {
        snprintf(hex + 2 * i, 3, "%02x", digest[i]);
    }
}

/*
 * vault_proof_fingerprint — the fingerprint of a file's content.
 *
 * Inputs:
 *   bytes, len — the content
 *   hex        — out: its SHA-256 in hex
 */
static inline void
vault_proof_fingerprint(const void *bytes, size_t len, char hex[VAULT_PROOF_HEX_SIZE])
{
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(bytes, (CC_LONG)len, digest);
    vault_proof_hex(digest, hex);
}

/*
 * vault_proof_parse — read one line of the record.
 *
 * Inputs:
 *   line  — the line, with or without its newline
 *   proof — out: the proof
 *
 * Output: the file's path within `line` (it runs to the line's end), or
 *         NULL when the line is not a proof.
 */
static inline const char *
vault_proof_parse(const char *line, vault_proof *proof)
{
    long long when;
    char      word[8];
    int       at = 0;                /* where the path starts               */
    if (sscanf(line, "%64[0-9a-f] %lld %7s%n", proof->sha256, &when, word, &at) != 3 ||
        strlen(proof->sha256) != VAULT_PROOF_HEX_SIZE - 1 || line[at] != ' ' ||
        (strcmp(word, "sound") != 0 && strcmp(word, "damaged") != 0)) {
        return NULL;
    }
    proof->when  = when;
    proof->sound = strcmp(word, "sound") == 0;
    return line + at + 1;
}

/*
 * vault_proof_is_path — whether a parsed line is about a file.
 *
 * Inputs:
 *   rest — vault_proof_parse's answer
 *   path — the file
 *
 * Output: true when it is.
 */
static inline bool
vault_proof_is_path(const char *rest, const char *path)
{
    size_t len = strcspn(rest, "\n");
    return len == strlen(path) && strncmp(rest, path, len) == 0;
}

/*
 * vault_proof_search — the newest proof in a record of some content, of a
 * file, or both.
 *
 * Inputs:
 *   record — the record; NULL for an empty one
 *   sha256 — the content's fingerprint; NULL for any
 *   path   — the file, links resolved; NULL for any
 *   out    — receives the proof
 *
 * Output: true when there is one.
 */
static inline bool
vault_proof_search(const char *record, const char *sha256, const char *path, vault_proof *out)
{
    bool found = false;
    for (const char *line = record; line != NULL && *line != '\0';) {
        vault_proof proof;
        const char *rest = vault_proof_parse(line, &proof);
        if (rest != NULL && (sha256 == NULL || strcmp(proof.sha256, sha256) == 0) &&
            (path == NULL || vault_proof_is_path(rest, path))) {
            *out  = proof;
            found = true;
        }
        line = strchr(line, '\n');
        line = line != NULL ? line + 1 : NULL;
    }
    return found;
}

/*
 * vault_proof_append — a record with a proof added, without an earlier one
 * of the same content at the same path and, beyond VAULT_PROOF_MAX, the
 * oldest.
 *
 * Inputs:
 *   record — the record; NULL for an empty one
 *   proof  — the proof
 *   path   — the file it is of, links resolved
 *
 * Output: the new record (free it), or NULL when memory runs out.
 */
static inline char *
vault_proof_append(const char *record, const vault_proof *proof, const char *path)
{
    size_t room  = (record != NULL ? strlen(record) : 0) + strlen(path) + 128;
    char  *out   = malloc(room);
    size_t len   = 0;
    long   count = 0;
    if (out == NULL) {
        return NULL;
    }
    for (const char *p = record; p != NULL && (p = strchr(p, '\n')) != NULL; p++) {
        count++;
    }
    for (const char *line = record; line != NULL && *line != '\0'; count--) {
        const char *end  = strchr(line, '\n');
        vault_proof old;
        const char *rest = end != NULL ? vault_proof_parse(line, &old) : NULL;
        if (rest != NULL && count < VAULT_PROOF_MAX &&
            !(strcmp(old.sha256, proof->sha256) == 0 && vault_proof_is_path(rest, path))) {
            memcpy(out + len, line, (size_t)(end + 1 - line));
            len += (size_t)(end + 1 - line);
        }
        line = end != NULL ? end + 1 : NULL;
    }
    snprintf(out + len, room - len, "%s %lld %s %s\n", proof->sha256, (long long)proof->when,
             proof->sound ? "sound" : "damaged", path);
    return out;
}

/*
 * vault_proof_open — a connection of the caller's own to the shared
 * database.
 *
 * Output: the connection (shared_db_close it); NULL when there is no
 *         shared database, or it is being restored.
 */
static inline shared_db *
vault_proof_open(void)
{
    char      *path = shared_db_path(NULL);
    shared_db *db   = path != NULL ? shared_db_open_existing(path, NULL) : NULL;
    free(path);
    return db;
}

/*
 * vault_proof_find — vault_proof_search over the shared database's record.
 * Opens a connection, so off the main thread by preference.
 *
 * Inputs:
 *   sha256, path, out — as vault_proof_search's
 *
 * Output: true when there is one; false also when it cannot be read.
 */
static inline bool
vault_proof_find(const char *sha256, const char *path, vault_proof *out)
{
    shared_db *db     = vault_proof_open();
    char      *record = NULL;
    if (db == NULL) {
        return false;
    }
    shared_settings_get(db, SHARED_SETTING_VAULT_PROOFS, &record, NULL);
    shared_db_close(db);
    bool found = vault_proof_search(record, sha256, path, out);
    free(record);
    return found;
}

/*
 * vault_proof_add — record a proof (Vault only) in one transaction.  May
 * wait for another app's write: not on the main thread.
 *
 * Inputs:
 *   proof — the proof
 *   path  — the file it is of, absolute (a link is followed)
 *
 * Output: 0, or -1 when it could not be recorded.
 */
static inline int
vault_proof_add(const vault_proof *proof, const char *path)
{
    char       real[PATH_MAX];
    shared_db *db = realpath(path, real) != NULL && strchr(real, '\n') == NULL ? vault_proof_open() : NULL;
    if (db == NULL) {
        return -1;
    }
    char *record = NULL;
    char *next   = NULL;
    int   rc     = shared_db_begin(db, NULL);
    if (rc == 0) {
        rc = shared_settings_get(db, SHARED_SETTING_VAULT_PROOFS, &record, NULL) < 0 ? -1 : 0;
        next = rc == 0 ? vault_proof_append(record, proof, real) : NULL;
        rc   = next != NULL ? shared_settings_set(db, SHARED_SETTING_VAULT_PROOFS, next, NULL) : -1;
        if (rc == 0) {
            rc = shared_db_commit(db, NULL);
        } else {
            shared_db_rollback(db);
        }
    }
    free(next);
    free(record);
    shared_db_close(db);
    return rc;
}

#endif /* VAULT_PROOF_H */
