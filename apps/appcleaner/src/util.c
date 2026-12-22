#include "util.h"

#include <ctype.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;

void
str_lower(char *s)
{
    for (; *s; s++)
        *s = (char)tolower((unsigned char)*s);
}

void
str_normalize(const char *src, char *out, size_t out_len)
{
    size_t j = 0;
    for (size_t i = 0; src[i] && j + 1 < out_len; i++) {
        if (isalnum((unsigned char)src[i]))
            out[j++] = (char)tolower((unsigned char)src[i]);
    }
    out[j] = '\0';
}

void
str_letters_only(const char *src, char *out, size_t out_len)
{
    size_t j = 0;
    for (size_t i = 0; src[i] && j + 1 < out_len; i++) {
        if (isalpha((unsigned char)src[i]))
            out[j++] = (char)tolower((unsigned char)src[i]);
    }
    out[j] = '\0';
}

int
str_icontains(const char *haystack, const char *needle)
{
    if (!needle || !*needle)
        return 1;
    if (!haystack)
        return 0;
    size_t nlen = strlen(needle);
    size_t hlen = strlen(haystack);
    if (nlen > hlen)
        return 0;
    for (size_t i = 0; i <= hlen - nlen; i++) {
        size_t j;
        for (j = 0; j < nlen; j++) {
            if (tolower((unsigned char)haystack[i + j]) !=
                tolower((unsigned char)needle[j]))
                break;
        }
        if (j == nlen)
            return 1;
    }
    return 0;
}

void
path_expand(const char *path, char *out, size_t out_len)
{
    if (path[0] == '~') {
        const char *home = getenv("HOME");
        if (!home)
            home = "/tmp";
        snprintf(out, out_len, "%s%s", home, path + 1);
    } else {
        snprintf(out, out_len, "%s", path);
    }
}

void
format_bytes(int64_t bytes, char *buf, size_t len)
{
    const char *units[] = {"B", "KB", "MB", "GB", "TB"};
    double val = (double)bytes;
    int u = 0;
    while (val >= 1024.0 && u < 4) {
        val /= 1024.0;
        u++;
    }
    if (u == 0)
        snprintf(buf, len, "%lld B", (long long)bytes);
    else
        snprintf(buf, len, "%.1f %s", val, units[u]);
}

static int64_t
size_recursive(const char *path)
{
    struct stat st;
    if (lstat(path, &st) != 0)
        return 0;
    if (!S_ISDIR(st.st_mode))
        return (int64_t)st.st_size;

    DIR *d = opendir(path);
    if (!d)
        return 0;

    int64_t total = 0;
    char child[4096];
    struct dirent *ent;

    while ((ent = readdir(d)) != NULL) {
        if (ent->d_name[0] == '.' &&
            (ent->d_name[1] == '\0' ||
             (ent->d_name[1] == '.' && ent->d_name[2] == '\0')))
            continue;
        snprintf(child, sizeof(child), "%s/%s", path, ent->d_name);
        total += size_recursive(child);
    }
    closedir(d);
    return total;
}

int64_t
dir_size(const char *path)
{
    return size_recursive(path);
}

int
shell_quote(const char *s, char *out, size_t out_len)
{
    size_t j = 0;

    /* Room for the opening quote, the closing quote and the terminator. */
    if (out_len < 3)
        return 0;
    out[j++] = '\'';
    for (size_t i = 0; s[i]; i++) {
        /* A single quote ends the quoted word, so it is spliced in as '\''. */
        if (s[i] == '\'') {
            if (j + 4 + 2 > out_len)
                return 0;
            memcpy(out + j, "'\\''", 4);
            j += 4;
        } else {
            if (j + 1 + 2 > out_len)
                return 0;
            out[j++] = s[i];
        }
    }
    out[j++] = '\'';
    out[j] = '\0';
    return 1;
}

int
run_tool(const char *const argv[], char *out, size_t out_len)
{
    int fds[2];
    if (pipe(fds) != 0)
        return 0;

    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_adddup2(&actions, fds[1], STDOUT_FILENO);
    posix_spawn_file_actions_addclose(&actions, fds[0]);
    posix_spawn_file_actions_addclose(&actions, fds[1]);
    posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0);

    pid_t pid;
    int spawned = posix_spawnp(&pid, argv[0], &actions, NULL, (char *const *)argv, environ) == 0;
    posix_spawn_file_actions_destroy(&actions);
    close(fds[1]);

    /* Read to the end even when out is full, or the program could block. */
    char chunk[4096];
    size_t len = 0;
    ssize_t got;
    while (spawned && ((got = read(fds[0], chunk, sizeof(chunk))) > 0 || (got < 0 && errno == EINTR))) {
        for (ssize_t i = 0; i < got && out != NULL && len + 1 < out_len; i++)
            out[len++] = chunk[i];
    }
    close(fds[0]);
    if (out != NULL && out_len > 0)
        out[len] = '\0';
    if (!spawned)
        return 0;

    int status;
    while (waitpid(pid, &status, 0) < 0) {
        if (errno != EINTR)
            return 0;
    }
    return WIFEXITED(status) && WEXITSTATUS(status) == 0;
}

int
confirm(const char *prompt)
{
    printf("%s [y/N] ", prompt);
    fflush(stdout);
    char buf[8];
    if (!fgets(buf, sizeof(buf), stdin))
        return 0;
    return buf[0] == 'y' || buf[0] == 'Y';
}
