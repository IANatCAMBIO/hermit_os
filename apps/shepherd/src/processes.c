/*
 * processes.c — what the kernel says about Claude Code's processes.
 */
#include "processes.h"

#include <libproc.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

/* The executable is <somewhere>/claude, or, as Claude Code's own installer
 * has put it, .../claude/versions/<version>. */
static const char *const claude_name = "claude";
static const char *const claude_versions = "/claude/versions/";

/*
 * process_read — see processes.h.
 */
bool
process_read(pid_t pid, process_info_t *info)
{
    struct proc_bsdinfo bsd;
    const char *device;

    if (proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, sizeof(bsd)) != (int)sizeof(bsd)) {
        return false;
    }
    info->started = (time_t)bsd.pbi_start_tvsec;
    info->tty[0] = '\0';
    device = bsd.e_tdev != (uint32_t)-1 ? devname((dev_t)bsd.e_tdev, S_IFCHR) : NULL;
    if (device != NULL && device[0] != '?') {
        snprintf(info->tty, sizeof(info->tty), "/dev/%s", device);
    }
    return true;
}

/*
 * process_claude_pids — see processes.h.  The name is taken from the
 * executable's path: a process can call itself anything.
 */
size_t
process_claude_pids(pid_t *pids, size_t max)
{
    int room = proc_listallpids(NULL, 0) + 64;   /* some may start meanwhile */
    pid_t *all = calloc((size_t)room, sizeof(*all));
    size_t count = 0;
    int found;

    if (all == NULL) {
        return 0;
    }
    found = proc_listallpids(all, room * (int)sizeof(*all));
    for (int i = 0; i < found && count < max; i++) {
        char path[PROC_PIDPATHINFO_MAXSIZE];
        const char *name;

        if (proc_pidpath(all[i], path, sizeof(path)) <= 0) {
            continue;
        }
        name = strrchr(path, '/');
        if ((name != NULL && strcmp(name + 1, claude_name) == 0) || strstr(path, claude_versions) != NULL) {
            pids[count++] = all[i];
        }
    }
    free(all);
    return count;
}
