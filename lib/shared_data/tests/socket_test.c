/*
 * socket_test.c — Unix sockets (src/shared_socket.h): private, replacing a
 * stale one, whole messages both ways, and the limits.
 */

#include "shared_socket.h"
#include "test_check.h"

#include <errno.h>
#include <stdlib.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <unistd.h>

/*
 * main — run the socket tests, in a folder of their own.  Under /tmp,
 * because a socket's path must be short.
 *
 * Output:
 *   0 when every check passed.
 */
int
main(void)
{
    char        folder[] = "/tmp/socket_test.XXXXXX";
    char        path[64];
    struct stat sb;
    size_t      size = 0;

    snprintf(path, sizeof path, "%s/s", mkdtemp(folder));
    check(shared_socket_connect(path) < 0 && errno == ENOENT, "nobody listens");
    close(shared_socket_listen(path));
    check(shared_socket_connect(path) < 0 && errno == ECONNREFUSED, "a socket left behind answers nobody");
    int server = shared_socket_listen(path);
    check(server >= 0, "and is replaced");
    check(stat(path, &sb) == 0 && (sb.st_mode & 0777) == 0600, "only this user may connect");

    int client = shared_socket_connect(path);
    int peer   = accept(server, NULL, NULL);
    check(client >= 0 && peer >= 0, "connected");
    shared_socket_limit(client, 0.2, 0.2);
    shared_socket_limit(peer, 0.2, 0.2);
    check(shared_socket_read(peer, 100, &size) == NULL && errno == EAGAIN, "a silent peer is given up on");

    /* Longer than one read, within the socket's buffer. */
    char sent[6000];
    memset(sent, 'x', sizeof sent);
    check(shared_socket_write(client, sent, sizeof sent), "a message is written whole");
    shutdown(client, SHUT_WR);
    char *got = shared_socket_read(peer, sizeof sent, &size);
    check(got != NULL && size == sizeof sent && memcmp(got, sent, size) == 0, "and read whole");
    free(got);
    check(shared_socket_write(peer, sent, sizeof sent), "the answer");
    close(peer);
    check(shared_socket_read(client, sizeof sent - 1, &size) == NULL && errno == EMSGSIZE, "one byte too long is refused");
    check(!shared_socket_write(client, sent, sizeof sent), "a peer that has gone is an error, not a signal");
    close(client);

    memset(sent, 'p', 104);
    sent[104] = '\0';
    check(!shared_socket_fits(sent) && shared_socket_connect(sent) < 0 && errno == ENAMETOOLONG, "a path too long");
    sent[103] = '\0';
    check(shared_socket_fits(sent), "the longest that fits");

    close(server);
    unlink(path);
    rmdir(folder);
    return check_result();
}
