/*
 * process_usage.h — how much of the Mac's processor and memory some
 * programs use.  Plain C.
 */
#ifndef PROCESS_USAGE_H
#define PROCESS_USAGE_H

#include <stddef.h>
#include <stdint.h>
#include <sys/types.h>

enum { process_name_max = 64 };

/* One running process, at one moment. */
typedef struct {
    pid_t    pid;
    char     name[process_name_max];
    uint64_t cpu_ns;        /* processor time used since it started     */
    uint64_t memory;        /* bytes, as Activity Monitor counts them   */
} process_usage_t;

/*
 * process_usage_read — the user's running processes of some names.
 *
 * Inputs:
 *   names  — the executables' names
 *   count  — how many names
 *   usages — receives the processes
 *   max    — how many it has room for
 *
 * Output: how many were found.
 */
size_t process_usage_read(const char *const *names, size_t count, process_usage_t *usages, size_t max);

#endif /* PROCESS_USAGE_H */
