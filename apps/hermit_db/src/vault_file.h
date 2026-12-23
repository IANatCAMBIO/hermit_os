/* ===========================================================================
 * vault_file.h — the Vault database: a KeePass file, checked, backed up and
 * restored without its master password
 *
 * Vault (apps/vault) keeps passwords in a KeePass file (.kdbx, or the old
 * .kdb) wherever the user put it.  This is what Hermit OS Database Manager
 * can do for such a file as an outsider: read it whole, say what format it
 * is, prove its structure, keep byte-for-byte copies, and put one back.
 * It is never decrypted, no password is ever asked for, and the live file
 * is never written except by a restore, which replaces it whole.
 *
 * What can be proved without the password (vault_bytes_check):
 *   KDBX 4   — every header field, the header's SHA-256, and the chain of
 *              encrypted blocks from the first to the end mark, which must
 *              be the file's last byte: truncation, a partial write or
 *              sync, and any change to the header are all found.
 *   KDBX 3, KeePass 1 — the header's fields and the encrypted part's
 *              length: a file cut to a multiple of 16 bytes passes.
 * What cannot: a flipped byte inside the encrypted data.  Its checksums are
 * keyed with the password.  Vault verifies them each time it unlocks or
 * saves a KDBX 4 file and records the fingerprint of what it verified
 * (lib/vault_proof); a file or backup with that fingerprint is the same
 * bytes, so what Vault found holds for it.
 *
 * Every read takes the whole file through one descriptor.  KeePass apps
 * save by writing a new file and renaming it over the old one, so that is
 * one version of it, never a mixture.
 *
 * No threads, no AppKit; strings are malloc'd and freed with free().  A
 * read may be slow (macOS downloads a file iCloud has evicted): workers only.
 * =========================================================================== */

#ifndef CDB_VAULT_FILE_H
#define CDB_VAULT_FILE_H

#include "cdb.h"

#include <limits.h>

/* A restore keeps the file it replaces in the backup folder under this
 * prefix and the usual backup name; no retention ever deletes one.         */
#define VAULT_RESTORE_ASIDE_PREFIX "pre-restore-"

/*
 * vault_bytes_check — is this a whole KeePass file (see the header above)?
 *
 * Inputs:
 *   bytes, len — the file's content
 *   format     — optional; receives what it is, "KDBX 4.0, AES-256,
 *                Argon2id (64 MiB, 30 passes)"; NULL when it is unknown
 *   detail     — receives the finding; NULL when the structure is whole
 *
 * Output: 0 when it is whole, 1 when it is damaged, -1 when it is not a
 *         KeePass file or of a version this build does not know.
 */
int vault_bytes_check(const unsigned char *bytes, size_t len, char **format, char **detail);

/*
 * vault_file_check — vault_bytes_check over a file, as a verdict.  The
 * verdict is `sealed`: a pass vouches for the structure alone, unless
 * Vault has proved these contents (proved_at).  Contents Vault found
 * damaged fail, whole or not.
 *
 * Inputs:
 *   path   — the file
 *   out    — receives the verdict, its previous detail freed; `ran` is
 *            false when the file could not be read or is not a KeePass file
 *   format — optional; receives the format in words, or NULL
 */
void vault_file_check(const char *path, cdb_health *out, char **format);

/* The Vault database's backups as a series (shared_db.h), with the storage
 * its names need.  Keep it in place while `series` is in use.              */
typedef struct {
    shared_backup_series series;
    char                 prefix[NAME_MAX + 1];   /* "Master-"               */
    char                 suffix[NAME_MAX + 1];   /* ".kdbx"                 */
} vault_series;

/*
 * vault_series_init — the series for one file: its backups carry its own
 * name ("Master-YYYYMMDD-HHMMSSZ.kdbx"), go to CDB_VAULT_BACKUP_DIR_NAME
 * beside the shared database unless told otherwise, and are byte-for-byte
 * copies, made only of a file whose structure is whole, so a damaged one
 * never pushes a good backup out; nor is one Vault found damaged copied,
 * and the newest backup it proved sound is never pruned.  A periodic pass declines to copy a file
 * identical to the newest backup.
 *
 * Inputs:
 *   vs   — receives the series
 *   path — the file (borrowed); NULL when only the folder is wanted
 */
void vault_series_init(vault_series *vs, const char *path);

/* Before the name of a fixed-name copy somebody changed (vault_copy_update). */
#define VAULT_COPY_ASIDE_PREFIX "changed-"

/*
 * vault_copy_update — keep a copy of the Vault database under its own name
 * in the backup folder ("Master.kdbx"), always the current version: a phone
 * can be pointed at it once and for all.  Written, whole, only when the
 * file has changed and is sound, as a backup is; it is given the file's own
 * time, and while size and time agree the file is not read.  The copy is for reading:
 * one somebody else changed (its SHA-256 is not the one last put there,
 * SHARED_SETTING_VAULT_COPY) is renamed VAULT_COPY_ASIDE_PREFIX, its name
 * and the time, not overwritten.
 *
 * Inputs:
 *   db   — an open read-write connection
 *   path — the Vault database
 *   err  — receives the reason on failure
 *
 * Output: 1 when the copy was written, 0 when it was current already or the
 *         file is itself in the backup folder, -1 on failure.
 */
int vault_copy_update(shared_db *db, const char *path, char **err);

/*
 * vault_file_restore — make `backup` the file at `path`.  In order: `guard`
 * is asked; `backup` is read and must be whole, and not one Vault found
 * damaged; the current file, damaged
 * or not, is copied into `backup_dir` as VAULT_RESTORE_ASIDE_PREFIX and a
 * backup's name; the new content is written to a hidden file beside `path`
 * and read back; the current file must still be what was copied (a sync
 * may have replaced it) and `guard` is asked again; then the new file is
 * renamed over it.  A failure at any step leaves the current file as it
 * was.  A missing current file is simply put back.
 *
 * Inputs:
 *   path       — the Vault database
 *   backup     — the file to restore
 *   backup_dir — where the replaced file is kept
 *   guard, ctx — as shared_db_restore's: nonzero refuses
 *   message    — receives the one-line outcome to show
 *
 * Output: 0 when `path` is the restored copy, -1 when it is not.
 */
int vault_file_restore(const char *path, const char *backup, const char *backup_dir,
                       shared_db_restore_guard guard, void *ctx, char **message);

/*
 * vault_backup_words — what is known of a backup's contents, for the
 * question before a restore.  Reads the file.
 *
 * Inputs:
 *   path — the backup
 *   now  — unix time to judge "today" against
 *
 * Output: a sentence: when Vault verified them, that it found them
 *         damaged, or that it has not verified them (free it).
 */
char *vault_backup_words(const char *path, int64_t now);

#endif /* CDB_VAULT_FILE_H */
