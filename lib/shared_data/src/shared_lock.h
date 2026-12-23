/*
 * shared_lock.h — one running copy of an app per data folder or database:
 * an exclusive lock on a file, which the system lets go of however the
 * process ends.  Plain C, and nothing of the database.
 */

#ifndef SHARED_LOCK_H
#define SHARED_LOCK_H

/*
 * shared_lock_take — take the lock, without waiting.
 *
 * Inputs:
 *   path — the lock file, made when missing; its folder must exist
 *
 * Output:
 *   the locked descriptor (closing it lets go of the lock; a child process
 *   does not inherit it), or -1 with errno set: EWOULDBLOCK when another
 *   process holds it, anything else when it could not be tried.
 */
int shared_lock_take(const char *path);

#endif /* SHARED_LOCK_H */
