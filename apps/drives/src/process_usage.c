/*
 * process_usage.c — processor time and memory, from the kernel.
 */
#include "process_usage.h"

#include <libproc.h>
#include <mach/mach_time.h>
#include <stdlib.h>
#include <string.h>

/*
 * wanted — whether a name is one of those asked for.
 *
 * Inputs:
 *   name  — the name
 *   names — those asked for
 *   count — how many
 *
 * Output: 1 if it is, else 0.
 */
static int
wanted(const char *name, const char *const *names, size_t count)
{
    for (size_t i = 0; i < count; i++) {
        if (strcmp(name, names[i]) == 0) {
            return 1;
        }
    }
    return 0;
}

/*
 * process_usage_read — see process_usage.h.
 */
size_t
process_usage_read(const char *const *names, size_t count, process_usage_t *usages, size_t max)
{
    int room = proc_listallpids(NULL, 0) + 64;      /* some may start meanwhile */
    pid_t *pids = calloc((size_t)room, sizeof(*pids));
    mach_timebase_info_data_t base;
    size_t found = 0;
    int running;

    if (pids == NULL) {
        return 0;
    }
    mach_timebase_info(&base);
    running = proc_listallpids(pids, room * (int)sizeof(*pids));
    for (int i = 0; i < running && found < max; i++) {
        process_usage_t *usage = &usages[found];
        struct rusage_info_v4 info;

        /* Another user's process has a name but tells nothing of its use. */
        if (proc_name(pids[i], usage->name, sizeof(usage->name)) <= 0 || !wanted(usage->name, names, count) ||
            proc_pid_rusage(pids[i], RUSAGE_INFO_V4, (rusage_info_t *)&info) != 0) {
            continue;
        }
        usage->pid = pids[i];
        /* The times are in the Mac's own ticks, which only on Intel are ns. */
        usage->cpu_ns = (info.ri_user_time + info.ri_system_time) * base.numer / base.denom;
        usage->memory = info.ri_phys_footprint;
        found++;
    }
    free(pids);
    return found;
}
