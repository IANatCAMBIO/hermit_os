/*
 * shared_socket.c — see shared_socket.h.
 */

#include "shared_socket.h"

#include <errno.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/un.h>
#include <unistd.h>

/* How many callers may wait to be accepted.                                */
#define BACKLOG 16

/*
 * open_socket — a socket and the address of a path.
 *
 * Inputs:
 *   path    — the socket's path
 *   address — out: its address
 *
 * Output:
 *   the descriptor, or -1 with errno set.
 */
static int
open_socket(const char *path, struct sockaddr_un *address)
{
    if (!shared_socket_fits(path)) {
        errno = ENAMETOOLONG;
        return -1;
    }
    memset(address, 0, sizeof *address);
    address->sun_family = AF_UNIX;
    strlcpy(address->sun_path, path, sizeof address->sun_path);
    return socket(AF_UNIX, SOCK_STREAM, 0);
}

/*
 * failed — close a socket that is of no use, keeping the reason.
 *
 * Inputs:
 *   fd — the descriptor
 *
 * Output:
 *   -1, errno as it was.
 */
static int
failed(int fd)
{
    int error = errno;
    close(fd);
    errno = error;
    return -1;
}

/*
 * set_limit — limit how long one read or one write waits.
 *
 * Inputs:
 *   fd      — the connection
 *   which   — SO_RCVTIMEO or SO_SNDTIMEO
 *   seconds — the limit
 */
static void
set_limit(int fd, int which, double seconds)
{
    /* Zero would mean no limit at all.                                     */
    seconds = fmax(seconds, 0);
    struct timeval limit = {
        .tv_sec  = (time_t)seconds,
        .tv_usec = (suseconds_t)(fmod(seconds, 1.0) * 999998) + 1,
    };
    setsockopt(fd, SOL_SOCKET, which, &limit, sizeof limit);
}

/* shared_socket_fits — documented in shared_socket.h.                      */
bool
shared_socket_fits(const char *path)
{
    return strlen(path) < sizeof ((struct sockaddr_un *)NULL)->sun_path;
}

/* shared_socket_listen — documented in shared_socket.h.                    */
int
shared_socket_listen(const char *path)
{
    struct sockaddr_un address;
    int fd = open_socket(path, &address);
    if (fd < 0) {
        return -1;
    }
    unlink(path);
    /* Private from the moment it is there, not only after a chmod.         */
    mode_t was   = umask(0177);
    int    bound = bind(fd, (struct sockaddr *)&address, sizeof address);
    umask(was);
    return bound == 0 && listen(fd, BACKLOG) == 0 ? fd : failed(fd);
}

/* shared_socket_connect — documented in shared_socket.h.                   */
int
shared_socket_connect(const char *path)
{
    struct sockaddr_un address;
    int fd = open_socket(path, &address);
    if (fd < 0) {
        return -1;
    }
    return connect(fd, (struct sockaddr *)&address, sizeof address) == 0 ? fd : failed(fd);
}

/* shared_socket_limit — documented in shared_socket.h.                     */
void
shared_socket_limit(int fd, double read_s, double write_s)
{
    int on = 1;
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof on);
    set_limit(fd, SO_RCVTIMEO, read_s);
    set_limit(fd, SO_SNDTIMEO, write_s);
}

/* shared_socket_write — documented in shared_socket.h.                     */
bool
shared_socket_write(int fd, const void *bytes, size_t size)
{
    const char *at = bytes;
    while (size > 0) {
        ssize_t n = write(fd, at, size);
        if (n < 0 && errno == EINTR) {
            continue;
        }
        if (n <= 0) {
            return false;
        }
        at   += n;
        size -= (size_t)n;
    }
    return true;
}

/* shared_socket_read — documented in shared_socket.h.                      */
char *
shared_socket_read(int fd, size_t most, size_t *size)
{
    size_t room    = 4096;
    char  *message = malloc(room);
    *size = 0;
    while (message != NULL) {
        ssize_t n = read(fd, message + *size, room - *size - 1);
        if (n < 0 && errno == EINTR) {
            continue;
        }
        if (n == 0) {
            message[*size] = '\0';
            return message;
        }
        *size += n > 0 ? (size_t)n : 0;
        if (n < 0 || *size > most) {
            int error = n < 0 ? errno : EMSGSIZE;
            free(message);
            errno = error;
            return NULL;
        }
        if (*size == room - 1) {
            room *= 2;
            char *larger = realloc(message, room);
            if (larger == NULL) {
                free(message);
            }
            message = larger;
        }
    }
    errno = ENOMEM;
    return NULL;
}
