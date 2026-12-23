/*
 * shared_socket.h — Unix sockets between programs of one user: listening
 * and connecting, time limits, and whole reads and writes.  Plain C, and
 * nothing of the database.
 */

#ifndef SHARED_SOCKET_H
#define SHARED_SOCKET_H

#include <stdbool.h>
#include <stddef.h>

/*
 * shared_socket_fits — whether a path is short enough for a socket's (at
 * most 103 bytes).
 *
 * Inputs:
 *   path — the path
 *
 * Output:
 *   whether it is.
 */
bool shared_socket_fits(const char *path);

/*
 * shared_socket_listen — listen on a socket only this user can open,
 * replacing one that a crash left behind.
 *
 * Inputs:
 *   path — the socket's path; its folder must exist
 *
 * Output:
 *   the descriptor, or -1 with errno set.
 */
int shared_socket_listen(const char *path);

/*
 * shared_socket_connect — connect to a listening socket.
 *
 * Inputs:
 *   path — the socket's path
 *
 * Output:
 *   the connection, ready for use as shared_socket_limit leaves it, or -1
 *   with errno set (nobody listens).
 */
int shared_socket_connect(const char *path);

/*
 * shared_socket_limit — limit how long one read and one write on a
 * connection wait, and make a write to a peer that has gone an error
 * rather than a signal.
 *
 * Inputs:
 *   fd      — the connection
 *   read_s  — seconds a read may wait; 0 or less for the shortest
 *   write_s — seconds a write may wait
 */
void shared_socket_limit(int fd, double read_s, double write_s);

/*
 * shared_socket_write — write all of a message.
 *
 * Inputs:
 *   fd    — the connection
 *   bytes — the message
 *   size  — its length
 *
 * Output:
 *   whether all of it was written.
 */
bool shared_socket_write(int fd, const void *bytes, size_t size);

/*
 * shared_socket_read — read until the peer has sent everything (it shuts
 * its side down).
 *
 * Inputs:
 *   fd   — the connection
 *   most — the longest message accepted, in bytes
 *   size — out: the message's length
 *
 * Output:
 *   the message (free), "" when the peer sent nothing; or NULL with errno
 *   set: EAGAIN when it took too long, EMSGSIZE when it is longer.
 */
char *shared_socket_read(int fd, size_t most, size_t *size);

#endif /* SHARED_SOCKET_H */
