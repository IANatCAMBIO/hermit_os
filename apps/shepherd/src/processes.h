/*
 * processes.h — what the kernel says about Claude Code's processes.
 */
#ifndef SHEPHERD_PROCESSES_H
#define SHEPHERD_PROCESSES_H

#include <stdbool.h>
#include <stddef.h>
#include <sys/types.h>

/* One process. */
typedef struct {
    time_t started;     /* seconds since the epoch                    */
    char   tty[32];     /* its terminal ("/dev/ttys001"); "" for none */
} process_info_t;

/*
 * process_read — when a process started and where it runs.
 *
 * Inputs:
 *   pid  — the process
 *   info — filled in on success
 *
 * Output:
 *   true if there is such a process.
 */
bool process_read(pid_t pid, process_info_t *info);

/*
 * process_claude_pids — the Claude Code processes running: told
 * by their executable, not by what they call themselves (the desktop app's
 * is "Claude").
 *
 * Inputs:
 *   pids — receives their ids
 *   max  — how many fit
 *
 * Output:
 *   how many there are in pids; at most max.
 */
size_t process_claude_pids(pid_t *pids, size_t max);

#endif /* SHEPHERD_PROCESSES_H */
