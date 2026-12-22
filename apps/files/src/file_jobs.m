#import "file_jobs.h"
#include <stdlib.h>

NSString * const files_jobs_ended_note = @"files_jobs_ended";

struct files_job {
    atomic_int       *cancel;   /* the flag in use: the caller's or own_cancel */
    atomic_int        own_cancel;
    struct files_job *next;
};

static files_job_t *jobs;       /* every job that has not ended; main thread only */

/*
 * files_job_begin — register work that is about to start.
 * Inputs/output are documented in file_jobs.h.
 */
files_job_t *
files_job_begin(atomic_int *cancel)
{
    NSCAssert(NSThread.isMainThread, @"jobs are registered on the main thread");
    files_job_t *job = calloc(1, sizeof *job);
    if (!job) abort();
    atomic_init(&job->own_cancel, 0);
    job->cancel = cancel ? cancel : &job->own_cancel;
    job->next   = jobs;
    jobs        = job;
    return job;
}

/*
 * files_job_cancel_flag — the flag the job polls.
 * Inputs/output are documented in file_jobs.h.
 */
atomic_int *
files_job_cancel_flag(files_job_t *job)
{
    return job->cancel;
}

/*
 * files_job_end — the work is over and its result has been shown.
 * Inputs are documented in file_jobs.h.
 */
void
files_job_end(files_job_t *job)
{
    NSCAssert(NSThread.isMainThread, @"jobs are ended on the main thread");
    files_job_t **link = &jobs;
    while (*link != job) link = &(*link)->next;
    *link = job->next;
    free(job);
    if (!jobs) {
        [NSNotificationCenter.defaultCenter postNotificationName:files_jobs_ended_note object:nil];
    }
}

/*
 * files_jobs_running — whether any registered job has not ended.
 * Output is documented in file_jobs.h.
 */
BOOL
files_jobs_running(void)
{
    return jobs != NULL;
}

/*
 * files_jobs_stop — set the cancel flag of every job.
 */
void
files_jobs_stop(void)
{
    for (files_job_t *job = jobs; job; job = job->next) atomic_store(job->cancel, 1);
}
