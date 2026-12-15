#ifndef DISK_H
#define DISK_H

/*
 * disk_usage — print disk usage for path, broken down by top-level child.
 *
 * Inputs:
 *   path  — directory to analyze
 *   top_n — show only the top N largest entries (0 = all)
 */
void disk_usage(const char *path, int top_n);

/*
 * disk_caches — analyze ~/Library/Caches and /Library/Caches.
 *
 * Inputs:
 *   execute — 0 = report only, 1 = prompt then delete
 */
void disk_caches(int execute);

/*
 * disk_logs — analyze ~/Library/Logs and /private/var/log.
 *
 * Inputs:
 *   execute — 0 = report only, 1 = prompt then delete
 */
void disk_logs(int execute);

#endif /* DISK_H */
