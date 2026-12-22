/*
 * file_jobs.h — the file work under way (copies, moves, deletions,
 * archives), so that Files does not quit in the middle of it.
 *
 * Whoever starts such work on a background queue registers it first and
 * ends it once it is over and reported. Everything here is for the main
 * thread; only the cancel flag is read on the job's own.
 */
#ifndef FILE_JOBS_H
#define FILE_JOBS_H

#import <Foundation/Foundation.h>
#include <stdatomic.h>

/* One registered job; made by files_job_begin, gone after files_job_end. */
typedef struct files_job files_job_t;

/* Posted on the main thread when the last registered job has ended. */
extern NSString * const files_jobs_ended_note;

/*
 * files_job_begin — register work that is about to start.
 *
 * Inputs:
 *   cancel — the job's own cancel flag, which must outlive the job, or NULL
 *            to be given one
 *
 * Output: the job; end it with files_job_end.
 */
files_job_t *files_job_begin(atomic_int *cancel);

/*
 * files_job_cancel_flag — the flag the job polls: non-zero = stop at the
 * next point where nothing is left half done.
 *
 * Inputs:
 *   job — a registered job
 *
 * Output: the flag files_job_begin was given, or the job's own.
 */
atomic_int *files_job_cancel_flag(files_job_t *job);

/*
 * files_job_end — the work is over and its result has been shown.
 *
 * Inputs:
 *   job — the job; not valid afterwards
 */
void files_job_end(files_job_t *job);

/*
 * files_jobs_running — whether any registered job has not ended.
 *
 * Output: YES if so.
 */
BOOL files_jobs_running(void);

/*
 * files_jobs_stop — set the cancel flag of every job. They end on their own
 * as soon as they can; files_jobs_ended_note tells when all have.
 */
void files_jobs_stop(void);

#endif /* FILE_JOBS_H */
