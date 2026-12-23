/* ===========================================================================
 * service.c — the daemon (see service.h)
 * =========================================================================== */

#include "service.h"
#include "app_files.h"
#include "identity.h"
#include "look.h"
#include "shared_lock.h"
#include "vault_file.h"

#include <dispatch/dispatch.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

/* What is known about one database, and which passes over it are running. */
typedef struct {
    char             *path;          /* the file; NULL: no Vault database   */
    cdb_health        health;        /* the last verdict                    */
    char             *format;        /* a KeePass file's, or NULL           */
    bool              checking;      /* a check is on its worker            */
    bool              check_again;   /* ... and is out of date already      */
    bool              adopting;      /* ... of a file not taken on yet      */
    bool              backing_up;    /* a backup pass is on its worker      */
    unsigned          probe_gen;     /* the probe whose answer is awaited   */
    bool              probing;
    int64_t           size;          /* the file's size, or -1              */
    char             *sha256;        /* its digest, or NULL                 */
    cdb_peer         *peers;         /* who has the file open, last scan    */
    size_t            peer_count;
    bool              scanning;      /* a scan is on its worker             */
    bool              scanned;       /* one of this file has landed         */
    bool              restoring;     /* a restore is on its worker          */
} tracked_file;

struct cdb_service {
    cdb_service_hooks hooks;
    shared_db        *db;            /* the main connection; NULL while the
                                        shared database is restored        */
    int               lock_fd;       /* the one-copy lock, or -1            */
    tracked_file      files[cdb_which_count];
    dispatch_source_t backup_timer;
    dispatch_source_t check_timer;
    dispatch_source_t proof_timer;
    char             *proofs;        /* Vault's record as last seen, or NULL */
    bool              stopped;       /* no hook is called again             */
    unsigned          refs;          /* the owner, plus one per pass in flight */
};

/* What the user is told each database is, at the head of a problem. */
static const char * const check_titles[cdb_which_count] = {
    "Database Integrity Check", "Vault Database Check"
};

/* ── Lifetime ────────────────────────────────────────────────────────────── */

/*
 * file_forget — free everything known about a file and leave the record of
 * no file.
 *
 * Inputs:
 *   f — the record; no check, probe, backup or restore of it is running
 */
static void
file_forget(tracked_file *f)
{
    cdb_health_clear(&f->health);
    free(f->path);
    free(f->format);
    free(f->sha256);
    free(f->peers);
    *f = (tracked_file){ .size = -1, .probe_gen = f->probe_gen, .scanning = f->scanning };
}

/*
 * file_busy — whether a pass that reads or replaces a file is running.
 *
 * Inputs:
 *   f — the file
 *
 * Output: true while one is.
 */
static bool
file_busy(const tracked_file *f)
{
    return f->checking || f->probing || f->backing_up || f->restoring;
}

/*
 * release — drop one reference; the last frees the struct.  A pass in
 * flight holds one, so a service stopped under it is freed when the pass
 * hands back, not before.
 *
 * Inputs:
 *   s — the service
 */
static void
release(cdb_service *s)
{
    if (--s->refs > 0) {
        return;
    }
    for (int i = 0; i < cdb_which_count; i++) {
        file_forget(&s->files[i]);
    }
    free(s->proofs);
    free(s);
}

/*
 * lock_take — take the one-copy lock of the database: a file named
 * CDB_LOCK_FILENAME in the folder SHARED_DB_RUN_DIR_NAME beside it, made
 * when missing, flock()ed exclusively.
 *
 * Inputs:
 *   db_path — the database file
 *   err     — receives the reason on failure
 *
 * Output: the locked descriptor (closing it releases the lock), or -1.
 */
static int
lock_take(const char *db_path, char **err)
{
    const char *slash = strrchr(db_path, '/');
    char       *lock  = NULL;
    if (asprintf(&lock, "%.*s/" SHARED_DB_RUN_DIR_NAME "/" CDB_LOCK_FILENAME, (int)(slash - db_path), db_path) < 0) {
        *err = strdup("out of memory");
        return -1;
    }
    char *name = strrchr(lock, '/');
    *name = '\0';
    mkdir(lock, 0700);               /* a failure shows in the open below   */
    *name = '/';
    int fd = shared_lock_take(lock);
    if (fd < 0 && errno == EWOULDBLOCK) {
        *err = strdup("another copy of " CDB_APP_NAME " is already looking after this database");
    } else if (fd < 0) {
        asprintf(err, "cannot take the lock %s: %s", lock, strerror(errno));
    }
    free(lock);
    return fd;
}

/*
 * report_problem — tell the owner something the user must see.
 *
 * Inputs:
 *   s       — the service
 *   title   — the headline
 *   message — the detail
 */
static void
report_problem(cdb_service *s, const char *title, const char *message)
{
    if (s->hooks.problem != NULL) {
        s->hooks.problem(s, title, message, s->hooks.ctx);
    }
}

/*
 * cdb_service_changed — see service.h.
 */
void
cdb_service_changed(cdb_service *s)
{
    if (s->hooks.state_changed != NULL) {
        s->hooks.state_changed(s, s->hooks.ctx);
    }
}

/* ── Timers ──────────────────────────────────────────────────────────────── */

/*
 * timer_arm — a repeating timer on the main queue.
 *
 * Inputs:
 *   first    — seconds until the first firing
 *   interval — seconds between firings
 *   handler  — what runs
 *
 * Output: the source, resumed; cancel and release it to stop it.
 */
static dispatch_source_t
timer_arm(double first, double interval, dispatch_block_t handler)
{
    dispatch_source_t t = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0,
                                                 dispatch_get_main_queue());
    dispatch_source_set_timer(t, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(first * NSEC_PER_SEC)),
                              (uint64_t)(interval * NSEC_PER_SEC), NSEC_PER_SEC);
    dispatch_source_set_event_handler(t, handler);
    dispatch_resume(t);
    return t;
}

/*
 * timer_stop — cancel a timer, if there is one.
 *
 * Inputs:
 *   timer — the source, or NULL
 */
static void
timer_stop(dispatch_source_t timer)
{
    if (timer != NULL) {
        dispatch_source_cancel(timer);
    }
}

/* ── What Vault proves ───────────────────────────────────────────────────── */

/*
 * proofs_changed — has Vault's record in the shared database changed since
 * it was last looked at?
 *
 * Inputs:
 *   s — the service
 *
 * Output: true when it has; the new one is then the one last seen.
 */
static bool
proofs_changed(cdb_service *s)
{
    char *now = NULL;
    if (shared_settings_get(s->db, SHARED_SETTING_VAULT_PROOFS, &now, NULL) < 0) {
        return false;
    }
    if (now == NULL ? s->proofs == NULL : s->proofs != NULL && strcmp(now, s->proofs) == 0) {
        free(now);
        return false;
    }
    free(s->proofs);
    s->proofs = now;
    return true;
}

/*
 * proofs_poll — when another process wrote to the shared database and Vault
 * recorded something in it, check the Vault database again.  A check
 * already running may have read the old record, so another follows it.
 *
 * Inputs:
 *   s — the service
 */
static void
proofs_poll(cdb_service *s)
{
    tracked_file *f = &s->files[cdb_vault];
    if (s->db == NULL || shared_db_changed(s->db) != 1 || !proofs_changed(s)) {
        return;
    }
    if (f->checking) {
        f->check_again = true;
    } else {
        cdb_service_check_now(s, cdb_vault);
    }
}

/*
 * proofs_watch — look for Vault's findings while there is a Vault database,
 * and wake for nothing while there is none.
 *
 * Inputs:
 *   s — the service; called whenever the Vault database changes
 */
static void
proofs_watch(cdb_service *s)
{
    if (s->files[cdb_vault].path == NULL) {
        timer_stop(s->proof_timer);
        s->proof_timer = NULL;
    } else if (s->proof_timer == NULL) {
        s->proof_timer = timer_arm(cdb_look_proof_poll_s, cdb_look_proof_poll_s, ^{ proofs_poll(s); });
    }
}

/* ── The probe and the check ─────────────────────────────────────────────── */

/*
 * A check or a probe: the file path copied for the worker, what it brings
 * back, and which probe generation it answers.  The worker never touches
 * the service.
 */
typedef struct {
    cdb_service *s;
    cdb_which    which;
    char        *path;
    bool         check;              /* run the integrity check first       */
    bool         adopt;              /* the file is to become the Vault
                                        database if it is one              */
    unsigned     gen;                /* the probe generation it answers     */
    cdb_health   verdict;
    char        *format;
    int64_t      size;
    char        *sha256;
} probe_job;

/* Defined with the backups below: a file just taken on is backed up. */
static void backup_launch(cdb_service *s, cdb_which which, bool periodic);

/*
 * vault_store — record which file the Vault database is, in one
 * transaction with forgetting when the previous one was backed up and why
 * that last failed.
 *
 * Inputs:
 *   db   — the main connection
 *   path — the file, or NULL for none
 *   err  — receives the reason on failure
 *
 * Output: 0 on success, -1 on failure (nothing changed).
 */
static int
vault_store(shared_db *db, const char *path, char **err)
{
    static const char * const stale[] = {
        SHARED_VAULT_KEY_PREFIX SHARED_SETTING_BACKUP_LAST_AT,
        SHARED_VAULT_KEY_PREFIX SHARED_SETTING_BACKUP_SAME_AT,
        SHARED_VAULT_KEY_PREFIX SHARED_SETTING_BACKUP_CLAIM_AT,
        SHARED_VAULT_KEY_PREFIX SHARED_SETTING_BACKUP_LAST_ERROR,
    };
    if (shared_db_begin(db, err) != 0) {
        return -1;
    }
    int rc = shared_settings_set(db, SHARED_SETTING_VAULT_PATH, path, err);
    for (size_t i = 0; rc == 0 && i < sizeof stale / sizeof *stale; i++) {
        rc = shared_settings_set(db, stale[i], NULL, err);
    }
    if (rc != 0) {
        shared_db_rollback(db);
        return -1;
    }
    return shared_db_commit(db, err);
}

/*
 * adopt_landed — the file to take on has been read: make it the Vault
 * database, or say why it cannot be.
 *
 * Inputs:
 *   s   — the service
 *   job — the check of the file
 *
 * Output: true when it is now the Vault database.
 */
static bool
adopt_landed(cdb_service *s, const probe_job *job)
{
    tracked_file *f   = &s->files[cdb_vault];
    char         *why = NULL;        /* why it was not taken on             */
    f->checking = f->probing = f->adopting = false;
    if (!job->verdict.ran) {
        why = strdup(job->verdict.detail != NULL ? job->verdict.detail : "The file could not be checked.");
    } else if (s->db == NULL) {
        why = strdup("The shared database, which records the choice, is closed.");
    } else {
        vault_store(s->db, job->path, &why);
    }
    if (why != NULL) {
        report_problem(s, "That file cannot be looked after", why);
        free(why);
        return false;
    }
    file_forget(f);
    f->path = strdup(job->path);
    proofs_watch(s);
    return true;
}

/*
 * probe_landed — on the main queue: record what the worker found, unless
 * the service stopped meanwhile or a newer probe outdates this one's
 * size and digest, and report.
 *
 * Inputs:
 *   job — the probe
 */
static void
probe_landed(probe_job *job)
{
    cdb_service  *s = job->s;
    tracked_file *f = &s->files[job->which];
    if (!s->stopped && (!job->adopt || adopt_landed(s, job))) {
        if (job->check) {
            cdb_health_clear(&f->health);
            f->health   = job->verdict;
            free(f->format);
            f->format   = job->format;
            job->format = NULL;            /* handed over, as is the detail */
            job->verdict.detail = NULL;
            f->checking = false;
            if (!f->health.ok) {
                char *message = cdb_words("%s\n\n%s",
                    f->health.ran ? "The database integrity check found issues:"
                                  : "The database integrity check could not be completed:",
                    f->health.detail != NULL ? f->health.detail : "no detail reported");
                report_problem(s, check_titles[job->which], message);
                free(message);
            }
        }
        if (job->gen == f->probe_gen) {
            f->probing = false;
            f->size    = job->size;
            free(f->sha256);
            f->sha256   = job->sha256;
            job->sha256 = NULL;            /* handed over                   */
        }
        if (job->adopt) {
            backup_launch(s, job->which, true);
        }
        if (job->check && f->check_again) {
            f->check_again = false;
            cdb_service_check_now(s, job->which);
        }
    }
    if (!s->stopped) {
        cdb_service_changed(s);
    }
    cdb_health_clear(&job->verdict);
    free(job->format);
    free(job->sha256);
    free(job->path);
    free(job);
    release(s);
}

/*
 * probe_start — start a probe, with or without the integrity check, on a
 * worker.  The check goes first so the size and digest describe the file
 * as the check left it (unchanged: it only reads).
 *
 * Inputs:
 *   s     — the service
 *   which — the database
 *   check — also run the integrity check
 *   adopt — a file to take on as the Vault database (checked in any case);
 *           NULL for the database's own
 */
static void
probe_start(cdb_service *s, cdb_which which, bool check, const char *adopt)
{
    tracked_file *f   = &s->files[which];
    probe_job    *job = calloc(1, sizeof *job);
    job->s     = s;
    job->which = which;
    job->path  = strdup(adopt != NULL ? adopt : f->path);
    job->check = check || adopt != NULL;
    job->adopt = adopt != NULL;
    job->gen   = ++f->probe_gen;
    job->size  = -1;
    f->probing  = true;
    f->checking = f->checking || job->check;
    f->adopting = job->adopt;
    s->refs++;
    cdb_service_changed(s);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        if (job->check && job->which == cdb_vault) {
            vault_file_check(job->path, &job->verdict, &job->format);
        } else if (job->check) {
            cdb_health_check_file(job->path, &job->verdict);
        }
        job->size   = cdb_file_size(job->path);
        job->sha256 = cdb_file_sha256(job->path);
        dispatch_async(dispatch_get_main_queue(), ^{ probe_landed(job); });
    });
}

/* ── Backups ─────────────────────────────────────────────────────────────── */

/*
 * A backup pass: the file path copied for the worker, what it did and
 * what it says when it is over.
 */
typedef struct {
    cdb_service      *s;
    cdb_which         which;
    char             *path;          /* the shared database: the policy     */
    char             *vault;         /* the Vault database, or NULL         */
    bool              periodic;
    cdb_backup_result result;
    char             *message;       /* NULL: nothing to say                */
} backup_job;

/*
 * backup_landed — on the main queue: release the in-flight guard, let the
 * window repaint its backup line (the last backup's time and any error
 * the module recorded), and report a Back Up Now that went wrong.  A
 * poll's failure is left to the backup line: it retries every poll.  One of
 * the Vault database also has the file checked again, unless the last check
 * already failed: a damaged file is not copied, and the user should not
 * have to wait for the daily check to hear of it.
 *
 * Inputs:
 *   job — the pass
 */
static void
backup_landed(backup_job *job)
{
    cdb_service  *s = job->s;
    tracked_file *f = &s->files[job->which];
    if (!s->stopped) {
        f->backing_up = false;
        if (!job->periodic && (job->result == cdb_backup_failed ||
                               job->result == cdb_backup_made_with_problem)) {
            report_problem(s, job->result == cdb_backup_failed ? "The backup failed"
                                                               : "The backup was made with a problem",
                           job->message != NULL ? job->message : "no detail reported");
        }
        if (job->which == cdb_vault && job->result == cdb_backup_failed && f->health.ok) {
            cdb_service_check_now(s, cdb_vault);
        }
        cdb_service_changed(s);
    }
    free(job->message);
    free(job->vault);
    free(job->path);
    free(job);
    release(s);
}

/*
 * backup_launch — start one pass on a worker unless one is in flight or
 * there is no usable folder.
 *
 * Inputs:
 *   s        — the service
 *   which    — the database; nothing happens for a Vault database that is
 *              not there, is being replaced, or is only being taken on
 *   periodic — the poll's due-check (silent when refused) or Back Up Now
 *              (the refusal reaches the problem hook)
 */
static void
backup_launch(cdb_service *s, cdb_which which, bool periodic)
{
    tracked_file *f = &s->files[which];
    if (f->backing_up || f->restoring || f->adopting || f->path == NULL || s->db == NULL) {
        return;
    }
    char *why = NULL;                /* why there is no usable folder       */
    char *dir = shared_db_backup_dir(s->db, &why);
    if (dir == NULL) {
        if (!periodic) {
            report_problem(s, "No backup was made", why != NULL ? why : "There is no backup folder.");
        }
        free(why);
        return;
    }
    free(dir);
    backup_job *job = calloc(1, sizeof *job);
    job->s        = s;
    job->which    = which;
    job->path     = strdup(s->files[cdb_shared].path);
    job->vault    = which == cdb_vault ? strdup(f->path) : NULL;
    job->periodic = periodic;
    f->backing_up = true;
    s->refs++;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        job->result = cdb_backup_run(job->which, job->path, job->vault, job->periodic, &job->message);
        dispatch_async(dispatch_get_main_queue(), ^{ backup_landed(job); });
    });
}

/* ── Who has the file open ───────────────────────────────────────────────── */

/*
 * A peer scan: the file path copied for the worker, and the list it
 * brings back.
 */
typedef struct {
    cdb_service *s;
    cdb_which    which;
    char        *path;
    cdb_peer    *peers;
    size_t       count;
} scan_job;

/*
 * scan_landed — on the main queue: take the list, unless the service
 * stopped or another file was chosen meanwhile, and report.
 *
 * Inputs:
 *   job — the scan
 */
static void
scan_landed(scan_job *job)
{
    cdb_service  *s = job->s;
    tracked_file *f = &s->files[job->which];
    if (!s->stopped) {
        f->scanning = false;
        if (f->path != NULL && strcmp(f->path, job->path) == 0) {
            free(f->peers);
            f->peers      = job->peers;    /* handed over                   */
            f->peer_count = job->count;
            job->peers    = NULL;
            f->scanned    = true;
        }
        cdb_service_changed(s);
    }
    free(job->peers);
    free(job->path);
    free(job);
    release(s);
}

/*
 * cdb_service_scan_peers — see service.h.
 */
void
cdb_service_scan_peers(cdb_service *s, cdb_which which)
{
    tracked_file *f = &s->files[which];
    if (f->scanning || f->path == NULL) {
        return;
    }
    scan_job *job = calloc(1, sizeof *job);
    job->s      = s;
    job->which  = which;
    job->path   = strdup(f->path);
    f->scanning = true;
    s->refs++;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        cdb_peers_read(job->which, job->path, &job->peers, &job->count);
        dispatch_async(dispatch_get_main_queue(), ^{ scan_landed(job); });
    });
}

/*
 * cdb_service_peers — see service.h.
 */
const cdb_peer *
cdb_service_peers(cdb_service *s, cdb_which which, size_t *count)
{
    *count = s->files[which].peer_count;
    return s->files[which].peers;
}

/*
 * cdb_service_scanned — see service.h.
 */
bool
cdb_service_scanned(cdb_service *s, cdb_which which)
{
    return s->files[which].scanned;
}

/* ── Start and stop ──────────────────────────────────────────────────────── */

/*
 * cdb_service_start — see service.h.
 */
cdb_service *
cdb_service_start(const cdb_service_hooks *hooks, cdb_open_kind *kind, char **err)
{
    cdb_service *s = calloc(1, sizeof *s);
    s->hooks   = *hooks;
    s->lock_fd = -1;
    s->refs    = 1;
    s->files[cdb_shared].size = s->files[cdb_vault].size = -1;
    char *why  = NULL;               /* the reason a step failed            */
    char *path = s->files[cdb_shared].path = shared_db_path(&why);
    if (path == NULL) {
        asprintf(err, "the database's location cannot be resolved: %s",
                 why != NULL ? why : "unknown error");
        free(why);
        release(s);
        return NULL;
    }
    s->lock_fd = lock_take(path, &why);
    if (s->lock_fd < 0) {
        *err = why;
        release(s);
        return NULL;
    }
    cdb_open_kind opened = cdb_open_adopted;
    s->db = cdb_open(path, &opened, &why);
    if (s->db == NULL) {
        *err = why;
        close(s->lock_fd);
        release(s);
        return NULL;
    }
    if (kind != NULL) {
        *kind = opened;
    }
    probe_start(s, cdb_shared, true, NULL);    /* every launch checks the files */
    if (shared_settings_get(s->db, SHARED_SETTING_VAULT_PATH, &s->files[cdb_vault].path, NULL) == 1) {
        probe_start(s, cdb_vault, true, NULL);
    }
    proofs_changed(s);                         /* what is there now is no news */
    proofs_watch(s);
    s->backup_timer = timer_arm(cdb_look_first_poll_s, SHARED_BACKUP_POLL_MIN * 60.0,
                                ^{
        backup_launch(s, cdb_shared, true);
        backup_launch(s, cdb_vault, true);
    });
    s->check_timer  = timer_arm(cdb_look_check_interval_s, cdb_look_check_interval_s,
                                ^{
        cdb_service_check_now(s, cdb_shared);
        cdb_service_check_now(s, cdb_vault);
    });
    return s;
}

/*
 * cdb_service_stop — see service.h.
 */
void
cdb_service_stop(cdb_service *s)
{
    if (s == NULL) {
        return;
    }
    s->stopped = true;
    timer_stop(s->backup_timer);
    timer_stop(s->check_timer);
    timer_stop(s->proof_timer);
    shared_db_close(s->db);
    s->db = NULL;
    if (s->lock_fd >= 0) {           /* last: the database is closed        */
        close(s->lock_fd);
        s->lock_fd = -1;
    }
    release(s);
}

/* ── The facts ───────────────────────────────────────────────────────────── */

/*
 * cdb_service_db — see service.h.
 */
shared_db *
cdb_service_db(cdb_service *s)
{
    return s->db;
}

/*
 * cdb_service_path — see service.h.
 */
const char *
cdb_service_path(cdb_service *s, cdb_which which)
{
    return s->files[which].path;
}

/*
 * cdb_service_health — see service.h.
 */
const cdb_health *
cdb_service_health(cdb_service *s, cdb_which which)
{
    return &s->files[which].health;
}

/*
 * cdb_service_format — see service.h.
 */
const char *
cdb_service_format(cdb_service *s, cdb_which which)
{
    return s->files[which].format;
}

/*
 * cdb_service_checking — see service.h.
 */
bool
cdb_service_checking(cdb_service *s, cdb_which which)
{
    return s->files[which].checking;
}

/*
 * cdb_service_backing_up — see service.h.
 */
bool
cdb_service_backing_up(cdb_service *s, cdb_which which)
{
    return s->files[which].backing_up;
}

/*
 * cdb_service_file_size — see service.h.
 */
int64_t
cdb_service_file_size(cdb_service *s, cdb_which which)
{
    return s->files[which].size;
}

/*
 * cdb_service_sha256 — see service.h.
 */
const char *
cdb_service_sha256(cdb_service *s, cdb_which which)
{
    return s->files[which].sha256;
}

/*
 * cdb_service_probing — see service.h.
 */
bool
cdb_service_probing(cdb_service *s, cdb_which which)
{
    return s->files[which].probing;
}

/* ── The passes on request ───────────────────────────────────────────────── */

/*
 * can_read — whether a check or probe of a database may start: there is
 * one, it is not being replaced (the shared database is closed then), and
 * no other file is being taken on in its place.
 *
 * Inputs:
 *   s     — the service
 *   which — the database
 *
 * Output: true when one may.
 */
static bool
can_read(const cdb_service *s, cdb_which which)
{
    const tracked_file *f = &s->files[which];
    return f->path != NULL && !f->restoring && !f->adopting && (which != cdb_shared || s->db != NULL);
}

/*
 * cdb_service_probe — see service.h.
 */
void
cdb_service_probe(cdb_service *s, cdb_which which)
{
    if (which == cdb_vault) {
        cdb_service_check_now(s, which);
    } else if (can_read(s, which)) {
        probe_start(s, which, false, NULL);
    }
}

/*
 * cdb_service_check_now — see service.h.
 */
void
cdb_service_check_now(cdb_service *s, cdb_which which)
{
    if (!s->files[which].checking && can_read(s, which)) {
        probe_start(s, which, true, NULL);
    }
}

/*
 * cdb_service_busy — see service.h.
 */
bool
cdb_service_busy(cdb_service *s, cdb_which which)
{
    return file_busy(&s->files[which]);
}

/*
 * cdb_service_backup_now — see service.h.
 */
void
cdb_service_backup_now(cdb_service *s)
{
    backup_launch(s, cdb_shared, false);
    backup_launch(s, cdb_vault, false);
}

/*
 * cdb_service_set_vault — see service.h.
 */
void
cdb_service_set_vault(cdb_service *s, const char *path)
{
    static const char title[] = "The Vault database was not changed";
    tracked_file     *f       = &s->files[cdb_vault];
    char              real[PATH_MAX];
    if (s->db == NULL || file_busy(f)) {
        report_problem(s, title, "A check, backup or restore is running; try again when it ends.");
        return;
    }
    if (path != NULL) {
        /* A link is followed once, now: a restore renames over the file. */
        probe_start(s, cdb_vault, true, realpath(path, real) != NULL ? real : path);
        return;
    }
    char *why = NULL;                /* why the choice was not recorded     */
    if (vault_store(s->db, NULL, &why) != 0) {
        report_problem(s, title, why != NULL ? why : "unknown error");
        free(why);
        return;
    }
    file_forget(f);
    proofs_watch(s);
    cdb_service_changed(s);
}

/* ── Restore ─────────────────────────────────────────────────────────────── */

/*
 * A restore: the paths copied for the worker and what it says when it is
 * over.
 */
typedef struct {
    cdb_service *s;
    cdb_which    which;
    char        *path;
    char        *backup;
    char        *dir;                /* the Vault backups' folder, or NULL  */
    int          rc;                 /* the restore's answer                */
    char        *message;
} restore_job;

/*
 * restore_landed — on the main queue: open the database again (the
 * restored copy, or the untouched file when the restore failed), report,
 * and check what is now there.  A database that will not open is a
 * problem the user must see; the service then stays closed (no backups,
 * no checks) until the app is started again.  After a restore of the Vault
 * database, which leaves that connection alone, only the report and the
 * check.
 *
 * Inputs:
 *   job — the restore
 */
static void
restore_landed(restore_job *job)
{
    cdb_service *s = job->s;
    if (!s->stopped) {
        s->files[job->which].restoring = false;
        char *why = NULL;            /* why the database did not open again */
        if (job->which == cdb_shared) {
            s->db = shared_db_open_existing(job->path, &why);
        }
        if (job->which == cdb_shared && s->db == NULL) {
            char *message = NULL;
            asprintf(&message, "%s\n\n%s\n\nQuit " CDB_APP_NAME " and start it again once "
                     "the file is back in place.",
                     job->message != NULL ? job->message : "Restore failed",
                     why != NULL ? why : "unknown error");
            report_problem(s, "The database could not be opened again", message);
            free(message);
        } else if (job->rc != 0) {
            report_problem(s, "The backup was not restored",
                           job->message != NULL ? job->message : "Restore failed");
        }
        free(why);
        cdb_service_check_now(s, job->which);  /* the verdict on what is there now */
        cdb_service_changed(s);
    }
    free(job->message);
    free(job->backup);
    free(job->dir);
    free(job->path);
    free(job);
    release(s);
}

/*
 * cdb_service_restore — see service.h.
 */
bool
cdb_service_restore(cdb_service *s, cdb_which which, const char *backup)
{
    static const char title[] = "The backup was not restored";
    tracked_file     *f       = &s->files[which];
    if (s->db == NULL || f->path == NULL) {
        report_problem(s, title, "The database is not open.");
        return false;
    }
    /* A Vault pass that records its outcome has the shared database open. */
    const tracked_file *vault = &s->files[cdb_vault];
    if (file_busy(f) || (which == cdb_shared && (vault->backing_up || vault->adopting))) {
        report_problem(s, title, "A check or a backup is running; try again when it ends.");
        return false;
    }
    char *why = NULL;                /* why there is no usable folder       */
    char *dir = which == cdb_vault ? shared_db_backup_dir(s->db, &why) : NULL;
    if (why != NULL) {
        report_problem(s, title, why);
        free(why);
        return false;
    }
    restore_job *job = calloc(1, sizeof *job);
    job->s      = s;
    job->which  = which;
    job->path   = strdup(f->path);
    job->backup = strdup(backup);
    job->dir    = dir;
    if (which == cdb_shared) {
        shared_db_close(s->db);      /* the restore needs every connection closed */
        s->db = NULL;
    }
    f->restoring = true;
    s->refs++;
    cdb_service_changed(s);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        job->rc = job->which == cdb_vault
            ? vault_file_restore(job->path, job->backup, job->dir, cdb_restore_guard, &job->which, &job->message)
            : cdb_restore(job->path, job->backup, &job->message);
        dispatch_async(dispatch_get_main_queue(), ^{ restore_landed(job); });
    });
    return true;
}

/*
 * cdb_service_restore_files — see service.h.
 */
void
cdb_service_restore_files(cdb_service *s, const char *archive)
{
    char *path   = strdup(s->files[cdb_shared].path);
    char *chosen = strdup(archive);
    s->refs++;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        char *message = NULL;
        int   rc      = app_files_restore(path, chosen, &message);
        free(path);
        free(chosen);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (rc != 0 && !s->stopped) {
                report_problem(s, "The apps' files were not restored", message);
            }
            free(message);
            release(s);
        });
    });
}

/*
 * cdb_service_restoring — see service.h.
 */
bool
cdb_service_restoring(cdb_service *s, cdb_which which)
{
    return s->files[which].restoring;
}
