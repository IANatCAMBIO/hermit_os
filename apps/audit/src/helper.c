/*
 * helper.c — Audit's helper: a small program that launchd keeps running as
 * root.  It looks at the Mac when asked, hears of changes as they happen,
 * and keeps the log, whether or not the app runs.  It changes nothing.
 *
 * Usage: audit_helper [<folder> <socket>]     (for the tests: any user)
 *
 * The app talks to it in lines, over a socket only administrators can open.
 * It asks:
 *   snapshot        look at everything
 *   history         the log's last part
 *   pin <key>       trust this public key, if none is trusted yet
 * and is told, the first two at once on connecting:
 *   state <text>    whether events are heard (WATCH_ in watch_events.h)
 *   key <hex>       the key trusted, or nothing
 *   event <time> <kind> <program> <detail>
 *   dirty           a watched file changed: a new snapshot is worth asking for
 *   begin snapshot, records, end snapshot; the same with history
 *
 * The key is why the baseline can lie in a database that any program of the
 * user's can write: the app checks its signature against this one, and only
 * root can change it here.
 *
 * All but the kernel's calls runs on the main queue, one thing at a time.
 */
#include "identity.h"
#include "record_text.h"
#include "snapshot.h"
#include "watch_events.h"

#include <dispatch/dispatch.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <signal.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>

enum {
    clients_max = 4,
    line_max = 512,             /* the longest line the app sends              */
    key_digits = 130,           /* an uncompressed P-256 point in hex          */
    recent_max = 32,            /* events remembered, to not repeat them       */
    repeat_s = 60,              /* the same event is told once in this time    */
    settle_s = 2,               /* files go on changing for a while            */
    admin_group = 80,
};
static const off_t log_max = 1 << 20;           /* then a new log is started, the last one kept */
static const off_t history_max = 128 << 10;     /* sent to the app                              */

typedef struct {
    int socket;                 /* -1 for a free place */
    dispatch_source_t source;
    char line[line_max];
    size_t length;
} client_t;

static client_t clients[clients_max];
static char key_path[PATH_MAX], log_path[PATH_MAX];
static const char *watching = WATCH_FAILED;

/* ── Telling the app ────────────────────────────────────────────────────── */

/*
 * drop_client — stop talking to one.
 *
 * Inputs:
 *   client — the client
 */
static void
drop_client(client_t *client)
{
    int socket = client->socket;

    client->socket = -1;
    /* The descriptor may only be closed, and its number used again, once the
     * source has let go of it. */
    dispatch_source_set_cancel_handler(client->source, ^{
        close(socket);
    });
    dispatch_source_cancel(client->source);
    dispatch_release(client->source);
}

/*
 * tell — send text; a client that does not take it is dropped.
 *
 * Inputs:
 *   client — the client
 *   bytes  — the text
 *   length — its length
 */
static void
tell(client_t *client, const char *bytes, size_t length)
{
    while (client->socket >= 0 && length > 0) {
        ssize_t sent = write(client->socket, bytes, length);

        if (sent < 0 && errno == EINTR) {
            continue;
        }
        if (sent <= 0) {
            drop_client(client);
            return;
        }
        bytes += sent;
        length -= (size_t)sent;
    }
}

/*
 * tell_all — send text to every client, and free it.
 *
 * Inputs:
 *   text — the text
 */
static void
tell_all(record_text *text)
{
    for (int i = 0; i < clients_max; i++) {
        tell(&clients[i], text->bytes, text->length);
    }
    free(text->bytes);
}

/* ── The key ────────────────────────────────────────────────────────────── */

/*
 * read_key — the public key trusted.
 *
 * Inputs:
 *   key — receives it in hex; empty for none
 */
static void
read_key(char key[key_digits + 1])
{
    int file = open(key_path, O_RDONLY | O_CLOEXEC);
    ssize_t got = file >= 0 ? read(file, key, key_digits) : 0;

    key[got == key_digits ? key_digits : 0] = '\0';
    if (file >= 0) {
        close(file);
    }
}

/*
 * pin_key — trust a public key, if none is trusted: replacing one takes root
 * (make forget-key).
 *
 * Inputs:
 *   key — the key in hex
 */
static void
pin_key(const char *key)
{
    int file;

    if (strlen(key) != key_digits || strspn(key, "0123456789abcdef") != key_digits) {
        return;
    }
    file = open(key_path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0644);
    if (file >= 0) {
        if (write(file, key, key_digits) != key_digits) {
            unlink(key_path);
        }
        close(file);
    }
}

/*
 * greeting — what a client is told first, and when either changes.
 *
 * Output: the text; free its bytes.
 */
static record_text
greeting(void)
{
    record_text text = { 0 };
    char key[key_digits + 1];

    read_key(key);
    RECORD_ADD(&text, "state", watching);
    RECORD_ADD(&text, "key", key);
    return text;
}

/* ── Events ─────────────────────────────────────────────────────────────── */

/*
 * is_repeat — whether the same event was told just now.
 *
 * Inputs:
 *   event — its record, without the time
 *   now   — the time
 *
 * Output: true if so; if not, it is remembered.
 */
static bool
is_repeat(const char *event, time_t now)
{
    static struct {
        char *event;
        time_t when;
    } recent[recent_max];
    static size_t next;

    for (size_t i = 0; i < recent_max; i++) {
        if (recent[i].event != NULL && now - recent[i].when < repeat_s && strcmp(recent[i].event, event) == 0) {
            return true;
        }
    }
    free(recent[next].event);
    recent[next].event = strdup(event);
    recent[next].when = now;
    next = (next + 1) % recent_max;
    return false;
}

/*
 * log_event — add a record to the log.
 *
 * Inputs:
 *   record — the record
 */
static void
log_event(const record_text *record)
{
    int file = open(log_path, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0600);
    struct stat info;

    if (file < 0) {
        return;
    }
    if (write(file, record->bytes, record->length) < 0) {
        perror(log_path);
    }
    if (fstat(file, &info) == 0 && info.st_size > log_max) {
        char old[PATH_MAX + 8];

        snprintf(old, sizeof old, "%s.old", log_path);
        rename(log_path, old);
    }
    close(file);
}

/*
 * tell_dirty — have the app ask for a snapshot, once files have settled.
 */
static void
tell_dirty(void)
{
    static bool waiting;

    if (waiting) {
        return;
    }
    waiting = true;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, settle_s * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        record_text text = { 0 };

        waiting = false;
        RECORD_ADD(&text, "dirty");
        tell_all(&text);
    });
}

/*
 * handle_event — log an event and tell the app.
 *
 * Inputs:
 *   kind, program, detail — the event; freed
 */
static void
handle_event(char *kind, char *program, char *detail)
{
    record_text event = { 0 }, record = { 0 }, line = { 0 };
    time_t now = time(NULL);
    char when[24];

    if (strcmp(kind, EVENT_CHANGE) == 0) {
        tell_dirty();
    }
    RECORD_ADD(&event, kind, program, detail);
    if (!is_repeat(event.bytes, now)) {
        snprintf(when, sizeof when, "%lld", (long long)now);
        RECORD_ADD(&record, when, kind, program, detail);
        log_event(&record);
        RECORD_ADD(&line, "event", when, kind, program, detail);
        tell_all(&line);
    }
    free(event.bytes);
    free(record.bytes);
    free(kind);
    free(program);
    free(detail);
}

/*
 * start_watching — hear of events, if that is not so already.  It is tried
 * again with each snapshot, as Full Disk Access may have been given.
 */
static void
start_watching(void)
{
    const char *before = watching;

    watching = watch_events_start(^(const char *kind, const char *program, const char *detail) {
        char *kept_kind = strdup(kind), *kept_program = strdup(program), *kept_detail = strdup(detail);

        if (kept_kind == NULL || kept_program == NULL || kept_detail == NULL) {
            abort();
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            handle_event(kept_kind, kept_program, kept_detail);
        });
    });
    if (strcmp(before, watching) != 0) {
        record_text text = greeting();

        tell_all(&text);
    }
}

/* ── Answering ──────────────────────────────────────────────────────────── */

/*
 * send_snapshot — look at the Mac, for a client.
 *
 * Inputs:
 *   client — the client
 */
static void
send_snapshot(client_t *client)
{
    record_text text = { 0 };

    start_watching();
    RECORD_ADD(&text, "begin", "snapshot");
    snapshot_take(&text);
    RECORD_ADD(&text, "end", "snapshot");
    tell(client, text.bytes, text.length);
    free(text.bytes);
}

/*
 * send_history — send the log's last part, whole lines of it.
 *
 * Inputs:
 *   client — the client
 */
static void
send_history(client_t *client)
{
    static const char begin[] = "begin\thistory\n", end[] = "end\thistory\n";
    int file = open(log_path, O_RDONLY | O_CLOEXEC);
    char *bytes = malloc((size_t)history_max);
    struct stat info;
    ssize_t got = 0;
    char *from = bytes;

    if (file >= 0 && bytes != NULL && fstat(file, &info) == 0) {
        off_t start = info.st_size > history_max ? info.st_size - history_max : 0;

        got = pread(file, bytes, (size_t)history_max, start);
        if (start > 0 && got > 0) {
            char *newline = memchr(bytes, '\n', (size_t)got);

            from = newline != NULL ? newline + 1 : bytes + got;
            got -= from - bytes;
        }
    }
    tell(client, begin, sizeof begin - 1);
    if (got > 0) {
        tell(client, from, (size_t)got);
    }
    tell(client, end, sizeof end - 1);
    free(bytes);
    if (file >= 0) {
        close(file);
    }
}

/*
 * answer — do what a client's line asks; one that asks nothing known is
 * ignored.
 *
 * Inputs:
 *   client — the client
 *   line   — the line, without its end
 */
static void
answer(client_t *client, const char *line)
{
    if (strcmp(line, "snapshot") == 0) {
        send_snapshot(client);
    } else if (strcmp(line, "history") == 0) {
        send_history(client);
    } else if (strncmp(line, "pin\t", 4) == 0) {
        record_text text;

        pin_key(line + 4);
        text = greeting();
        tell_all(&text);
    }
}

/*
 * hear_client — a client sent something, or has gone.
 *
 * Inputs:
 *   client — the client
 */
static void
hear_client(client_t *client)
{
    ssize_t got = read(client->socket, client->line + client->length, line_max - client->length);
    char *newline;

    if (got <= 0) {
        if (got == 0 || (errno != EINTR && errno != EAGAIN)) {
            drop_client(client);
        }
        return;
    }
    client->length += (size_t)got;
    while (client->socket >= 0 && (newline = memchr(client->line, '\n', client->length)) != NULL) {
        char line[line_max];
        size_t length = (size_t)(newline - client->line);

        memcpy(line, client->line, length);
        line[length] = '\0';
        client->length -= length + 1;
        memmove(client->line, newline + 1, client->length);
        answer(client, line);
    }
    if (client->socket >= 0 && client->length == line_max) {
        drop_client(client);
    }
}

/*
 * accept_client — the app has connected.
 *
 * Inputs:
 *   listener — the socket it connected to
 */
static void
accept_client(int listener)
{
    const struct timeval patience = { .tv_sec = 5 };
    const int yes = 1, room = 256 << 10;
    int socket = accept(listener, NULL, NULL);
    client_t *client = NULL;
    record_text text;

    for (int i = 0; i < clients_max && client == NULL; i++) {
        client = clients[i].socket < 0 ? &clients[i] : NULL;
    }
    if (socket < 0 || client == NULL) {
        if (socket >= 0) {
            close(socket);
        }
        return;
    }
    fcntl(socket, F_SETFD, FD_CLOEXEC);
    setsockopt(socket, SOL_SOCKET, SO_SNDTIMEO, &patience, sizeof patience);
    setsockopt(socket, SOL_SOCKET, SO_SNDBUF, &room, sizeof room);
    setsockopt(socket, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof yes);
    client->socket = socket;
    client->length = 0;
    client->source = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)socket, 0,
                                            dispatch_get_main_queue());
    dispatch_source_set_event_handler(client->source, ^{
        if (client->socket == socket) {
            hear_client(client);
        }
    });
    dispatch_resume(client->source);
    text = greeting();
    tell(client, text.bytes, text.length);
    free(text.bytes);
}

/*
 * listen_at — make the socket.
 *
 * Inputs:
 *   path — where
 *
 * Output: the socket, or -1 with the reason printed.
 */
static int
listen_at(const char *path)
{
    struct sockaddr_un address = { .sun_family = AF_UNIX };
    int listener = socket(AF_UNIX, SOCK_STREAM, 0);
    mode_t mask;
    int bound;

    if (strlcpy(address.sun_path, path, sizeof address.sun_path) >= sizeof address.sun_path || listener < 0) {
        fprintf(stderr, "%s: cannot be a socket\n", path);
        return -1;
    }
    fcntl(listener, F_SETFD, FD_CLOEXEC);
    unlink(path);
    mask = umask(0117);         /* administrators and root alone, from the start */
    bound = bind(listener, (struct sockaddr *)&address, sizeof address);
    umask(mask);
    if (bound != 0 || (geteuid() == 0 && chown(path, 0, admin_group) != 0) || listen(listener, clients_max) != 0) {
        perror(path);
        close(listener);
        return -1;
    }
    return listener;
}

/*
 * main — run until stopped.
 *
 * Inputs:
 *   argc, argv — see the top
 *
 * Output: 1 if it cannot start, 2 on bad usage; otherwise it does not return.
 */
int
main(int argc, char **argv)
{
    const char *folder = argc == 3 ? argv[1] : AUDIT_HELPER_DIR;
    dispatch_source_t connections;
    int listener;

    if (argc != 1 && argc != 3) {
        fprintf(stderr, "usage: %s [<folder> <socket>]\n", argv[0]);
        return 2;
    }
    if (argc == 1 && geteuid() != 0) {
        fprintf(stderr, "%s has to run as root\n", argv[0]);
        return 1;
    }
    umask(022);
    signal(SIGPIPE, SIG_IGN);
    if (mkdir(folder, 0755) != 0 && errno != EEXIST) {
        perror(folder);
        return 1;
    }
    snprintf(key_path, sizeof key_path, "%s/%s", folder, AUDIT_KEY_FILE);
    snprintf(log_path, sizeof log_path, "%s/%s", folder, AUDIT_LOG_FILE);
    for (int i = 0; i < clients_max; i++) {
        clients[i].socket = -1;
    }
    listener = listen_at(argc == 3 ? argv[2] : AUDIT_SOCKET);
    if (listener < 0) {
        return 1;
    }
    connections = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, (uintptr_t)listener, 0,
                                         dispatch_get_main_queue());
    dispatch_source_set_event_handler(connections, ^{
        accept_client(listener);
    });
    dispatch_resume(connections);
    start_watching();
    dispatch_main();
}
