/*
 * service_test.c — the daemon (src/service.h) on a scratch database: the
 * start creates the file and runs the launch check, whose verdict and the
 * probe's size and digest land on the main thread; the one-copy lock; the
 * first poll's backup; Back Up Now; a check that cannot run reaching the
 * problem hook; the Vault database taken on, backed up, damaged,
 * remembered and forgotten; a stop under a running pass that reports to no
 * one.
 */

#include "check.h"
#include "vault_proof.h"
#include "service.h"

#include <limits.h>
#include <pthread.h>
#include <sys/stat.h>
#include <unistd.h>

/* What the hooks saw. */
static int   changes;                /* state_changed calls                 */
static char  last_problem[512];      /* the title                           */
static char  problems[2048];         /* every title since it was cleared    */
static bool  on_main;                /* every hook ran on the main thread   */

/*
 * on_changed — the state_changed hook.
 *
 * Inputs:
 *   service — the service (unused)
 *   ctx     — unused
 */
static void
on_changed(cdb_service *service, void *ctx)
{
    (void)service;
    (void)ctx;
    on_main = on_main && pthread_main_np() != 0;
    changes++;
}

/*
 * on_problem — the problem hook.
 *
 * Inputs:
 *   service — the service (unused)
 *   title   — the headline
 *   message — the detail (unused)
 *   ctx     — unused
 */
static void
on_problem(cdb_service *service, const char *title, const char *message, void *ctx)
{
    (void)service;
    (void)message;
    (void)ctx;
    on_main = on_main && pthread_main_np() != 0;
    snprintf(last_problem, sizeof last_problem, "%s", title);
    strlcat(problems, title, sizeof problems);
    strlcat(problems, "\n", sizeof problems);
}

static const cdb_service_hooks hooks = { on_changed, on_problem, NULL };

/*
 * wait_check — pump until the running check lands.
 *
 * Inputs:
 *   s     — the service
 *   which — the database
 *
 * Output: true when it landed in time.
 */
static bool
wait_check(cdb_service *s, cdb_which which)
{
    CFAbsoluteTime end = CFAbsoluteTimeGetCurrent() + 20.0;
    while (cdb_service_checking(s, which) && CFAbsoluteTimeGetCurrent() < end) {
        check_pump(NULL, 0.05);
    }
    return !cdb_service_checking(s, which);
}

/*
 * wait_backup — pump until the running backup pass lands.
 *
 * Inputs:
 *   s     — the service
 *   which — the database
 *
 * Output: true when it landed in time.
 */
static bool
wait_backup(cdb_service *s, cdb_which which)
{
    CFAbsoluteTime end = CFAbsoluteTimeGetCurrent() + 20.0;
    while (cdb_service_backing_up(s, which) && CFAbsoluteTimeGetCurrent() < end) {
        check_pump(NULL, 0.05);
    }
    return !cdb_service_backing_up(s, which);
}

/*
 * put_file — write a small sound KDBX 3 file, or cut an existing one.
 *
 * Inputs:
 *   path   — the file
 *   filler — the byte its encrypted part repeats, so files can differ
 *   blocks — cipher blocks of it to write; half a block more when negative
 *
 * Output: true when written.
 */
static bool
put_file(const char *path, unsigned char filler, int blocks)
{
    static const struct { unsigned char id, len; } fields[] = {
        { 2, 16 }, { 3, 4 }, { 4, 32 }, { 5, 32 }, { 6, 8 }, { 7, 16 }, { 8, 32 }, { 9, 32 }, { 10, 4 }, { 0, 4 },
    };
    static const unsigned char start[] = { 3, 0xD9, 0xA2, 0x9A, 0x67, 0xFB, 0x4B, 0xB5, 1, 0, 3, 0 };
    unsigned char              zero[32] = { 0 };
    unsigned char              block[16];
    FILE                      *f = fopen(path, "wb");
    if (f == NULL) {
        return false;
    }
    memset(block, filler, sizeof block);
    fwrite(start, 1, sizeof start, f);
    for (size_t i = 0; i < sizeof fields / sizeof *fields; i++) {
        unsigned char head[3] = { fields[i].id, fields[i].len, 0 };
        fwrite(head, 1, sizeof head, f);
        fwrite(zero, 1, fields[i].len, f);
    }
    for (int i = 0; i < abs(blocks); i++) {
        fwrite(block, 1, sizeof block, f);
    }
    if (blocks < 0) {
        fwrite(block, 1, sizeof block / 2, f);
    }
    return fclose(f) == 0;
}

/*
 * test_vault — the Vault database through the daemon: refused when it is
 * no KeePass file, taken on, checked and backed up at once, not copied
 * again while unchanged, a damaged one reported and never copied,
 * remembered over a restart, forgotten on request.
 *
 * Inputs:
 *   s    — the service, idle
 *   path — the shared database, for a place to put files
 *
 * Output: the service, started again.
 */
static cdb_service *
test_vault(cdb_service *s, const char *path)
{
    char vault[1100], other[1100], real[PATH_MAX];
    snprintf(vault, sizeof vault, "%.*s/Master.kdbx", (int)(strrchr(path, '/') - path), path);
    snprintf(other, sizeof other, "%s.txt", vault);
    check(cdb_service_path(s, cdb_vault) == NULL, "vault: none until one is chosen");
    cdb_service_check_now(s, cdb_vault);
    cdb_service_backup_now(s);
    check(!cdb_service_checking(s, cdb_vault) && !cdb_service_backing_up(s, cdb_vault),
          "vault: nothing runs without one");
    wait_backup(s, cdb_shared);

    FILE *f = fopen(other, "w");
    fputs("not a KeePass file\n", f);
    fclose(f);
    last_problem[0] = '\0';
    cdb_service_set_vault(s, other);
    check(wait_check(s, cdb_vault) && strcmp(last_problem, "That file cannot be looked after") == 0 &&
          cdb_service_path(s, cdb_vault) == NULL, "vault: a file that is not KeePass's is refused");

    check(put_file(vault, 'a', 4) && realpath(vault, real) != NULL, "vault: a KeePass file");
    last_problem[0] = '\0';
    cdb_service_set_vault(s, vault);
    check(wait_check(s, cdb_vault) && cdb_service_path(s, cdb_vault) != NULL &&
          strcmp(cdb_service_path(s, cdb_vault), real) == 0 && cdb_service_health(s, cdb_vault)->ok &&
          cdb_service_format(s, cdb_vault) != NULL && strlen(cdb_service_sha256(s, cdb_vault)) == 64,
          "vault: it is taken on, sound, with its format and digest");
    /* The pass starts as the check lands, and may be over by now. */
    check(wait_backup(s, cdb_vault) &&
          cdb_backup_time(cdb_service_db(s), cdb_vault, SHARED_SETTING_BACKUP_LAST_AT) > 0 && last_problem[0] == '\0',
          "vault: its first backup is made at once");

    vault_proof proof = { .when = 1700000000, .sound = true };
    snprintf(proof.sha256, sizeof proof.sha256, "%s", cdb_service_sha256(s, cdb_vault));
    check(vault_proof_add(&proof, vault) == 0, "vault: Vault verifies its contents");
    CFAbsoluteTime end = CFAbsoluteTimeGetCurrent() + 20.0;
    while (cdb_service_health(s, cdb_vault)->proved_at == 0 && CFAbsoluteTimeGetCurrent() < end) {
        check_pump(NULL, 0.05);
    }
    check(cdb_service_health(s, cdb_vault)->proved_at == proof.when, "vault: and the verdict follows by itself");
    wait_check(s, cdb_vault);

    check(put_file(vault, 'b', -4), "vault: the file is cut short");
    problems[0] = '\0';
    cdb_service_backup_now(s);
    check(cdb_service_backing_up(s, cdb_shared) && cdb_service_backing_up(s, cdb_vault),
          "back up now: both databases at once");
    wait_backup(s, cdb_shared);
    check(wait_backup(s, cdb_vault) && strstr(problems, "The backup failed\n") != NULL,
          "vault: a damaged file is not backed up");
    check(wait_check(s, cdb_vault) && strstr(problems, "Vault Database Check\n") != NULL &&
          !cdb_service_health(s, cdb_vault)->ok && cdb_service_health(s, cdb_vault)->ran,
          "vault: and the check that follows says it is damaged");
    check(cdb_service_health(s, cdb_shared)->ok, "vault: the shared database's verdict is its own");

    cdb_service_stop(s);
    s = cdb_service_start(&hooks, NULL, NULL);
    check(s != NULL && cdb_service_path(s, cdb_vault) != NULL && cdb_service_checking(s, cdb_vault),
          "vault: remembered, and checked, at the next start");
    wait_check(s, cdb_vault);
    wait_check(s, cdb_shared);
    cdb_service_set_vault(s, NULL);
    check(cdb_service_path(s, cdb_vault) == NULL && access(vault, F_OK) == 0,
          "vault: forgotten on request, the file left where it is");
    return s;
}

int
main(void)
{
    const char *path = check_sandbox();
    on_main = true;

    cdb_open_kind kind = cdb_open_adopted;
    char         *err  = NULL;
    cdb_service  *s    = cdb_service_start(&hooks, &kind, &err);
    check(s != NULL, "start: the service starts");
    if (s == NULL) {
        printf("  %s\n", err != NULL ? err : "?");
        return check_result();
    }
    check(kind == cdb_open_created && strcmp(cdb_service_path(s, cdb_shared), path) == 0,
          "start: the database was created at the sandbox path");
    check(cdb_service_checking(s, cdb_shared) && cdb_service_probing(s, cdb_shared), "start: the launch check and probe are running");
    check(cdb_service_health(s, cdb_shared)->when == 0, "start: no verdict yet");

    check(wait_check(s, cdb_shared), "check: the launch check lands");
    check(cdb_service_health(s, cdb_shared)->ok && cdb_service_health(s, cdb_shared)->when > 0, "check: a fresh database passes");
    check(!cdb_service_probing(s, cdb_shared) && cdb_service_file_size(s, cdb_shared) > 0 &&
          cdb_service_sha256(s, cdb_shared) != NULL && strlen(cdb_service_sha256(s, cdb_shared)) == 64,
          "probe: the size and digest landed with the check");
    check(on_main && changes >= 2, "hooks: every hook ran on the main thread");

    cdb_service *second = cdb_service_start(&hooks, NULL, &err);
    check(second == NULL && err != NULL && strstr(err, "already") != NULL,
          "lock: a second copy on the same database is refused as already running");
    free(err);
    err = NULL;

    /* The first poll, a few seconds after launch: a backup is due (none
     * was ever made), so one is made.                                     */
    CFAbsoluteTime end = CFAbsoluteTimeGetCurrent() + 15.0;
    while (cdb_backup_time(cdb_service_db(s), cdb_shared, SHARED_SETTING_BACKUP_LAST_AT) == 0 &&
           CFAbsoluteTimeGetCurrent() < end) {
        check_pump(NULL, 0.1);
    }
    check(wait_backup(s, cdb_shared) && cdb_backup_time(cdb_service_db(s), cdb_shared, SHARED_SETTING_BACKUP_LAST_AT) > 0,
          "poll: the first poll after launch makes the backup that was due");

    int64_t first_at = cdb_backup_time(cdb_service_db(s), cdb_shared, SHARED_SETTING_BACKUP_LAST_AT);
    last_problem[0] = '\0';
    sleep(1);                        /* the stamp is in whole seconds       */
    cdb_service_backup_now(s);
    check(cdb_service_backing_up(s, cdb_shared), "back up now: a pass is in flight");
    check(wait_backup(s, cdb_shared) && cdb_backup_time(cdb_service_db(s), cdb_shared, SHARED_SETTING_BACKUP_LAST_AT) > first_at &&
          last_problem[0] == '\0',
          "back up now: a second backup is made, and a success reaches no hook");

    /* A check that cannot run: the file moved aside, as a restore does
     * (the main connection keeps the open inode; the check's own
     * connection finds nothing at the path).                             */
    char aside[1100];
    snprintf(aside, sizeof aside, "%s.aside", path);
    check(rename(path, aside) == 0, "update: the file is moved aside");
    last_problem[0] = '\0';
    cdb_service_check_now(s, cdb_shared);
    check(cdb_service_checking(s, cdb_shared), "update: a check is in flight");
    cdb_service_check_now(s, cdb_shared);
    check(wait_check(s, cdb_shared), "update: it lands");
    check(rename(aside, path) == 0, "update: the file is put back");
    check(!cdb_service_health(s, cdb_shared)->ok && !cdb_service_health(s, cdb_shared)->ran,
          "update: a check that found no file did not run");
    check(strcmp(last_problem, "Database Integrity Check") == 0, "update: and reaches the problem hook");

    cdb_service_check_now(s, cdb_shared);
    check(wait_check(s, cdb_shared) && cdb_service_health(s, cdb_shared)->ok, "update: the next check passes again");

    size_t count = 0;
    check(cdb_service_peers(s, cdb_shared, &count) == NULL && count == 0, "peers: no list before the first scan");
    cdb_service_scan_peers(s, cdb_shared);
    check(!cdb_service_scanned(s, cdb_shared), "peers: nobody is known before the scan lands");
    end = CFAbsoluteTimeGetCurrent() + 20.0;
    while (!cdb_service_scanned(s, cdb_shared) && CFAbsoluteTimeGetCurrent() < end) {
        check_pump(NULL, 0.05);
    }
    const cdb_peer *peers = cdb_service_peers(s, cdb_shared, &count);
    bool me = false;
    for (size_t i = 0; i < count; i++) {
        me = me || peers[i].pid == getpid();
    }
    check(cdb_service_scanned(s, cdb_shared) && me, "peers: the scan lands with this process in the list");

    s = test_vault(s, path);

    /* Stop under a running check: nothing reports after the stop.       */
    cdb_service_check_now(s, cdb_shared);
    int seen = changes;              /* the start of the check is announced */
    cdb_service_stop(s);
    check_pump(NULL, 3.0);
    check(changes == seen, "stop: a pass still running reports to no one");
    return check_result();
}
