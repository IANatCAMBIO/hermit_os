/*
 * shared_config.c — see shared_config.h.
 *
 * The file is kept as its lines, so that comments and other groups survive
 * a save.  A value is escaped as GKeyFile does: \n, \t, \r and \\, and the
 * spaces it starts with as \s.
 */

#include "shared_config.h"

#include <errno.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

static const char *const blanks = " \t\r\n\v\f";

/* One line of the file.                                                    */
typedef struct {
    char *text;                      /* as written, without its line end    */
    char *key;                       /* NULL unless it is a setting of the
                                      * module's group                      */
} config_line;

struct shared_config {
    char        *path;
    char        *group;
    char        *problem;            /* why the file was not loaded         */
    config_line *lines;
    size_t       n_lines;
    bool         read_only;          /* a bad file is in the way            */
    int          holds;              /* shared_config_hold without release  */
    bool         unsaved;            /* changed since the last save         */
};

/*
 * need — a result that is not NULL; out of memory ends the program.
 *
 * Inputs:
 *   memory — what an allocation returned
 *
 * Output:
 *   the same.
 */
static void *
need(void *memory)
{
    if (memory == NULL) {
        abort();
    }
    return memory;
}

/*
 * insert_line — put a line into the file.
 *
 * Inputs:
 *   config — the settings
 *   at     — its place, up to n_lines
 *   text   — the line; now the settings' own
 *   key    — its key, now the settings' own; or NULL
 */
static void
insert_line(shared_config *config, size_t at, char *text, char *key)
{
    config->lines = need(realloc(config->lines, (config->n_lines + 1) * sizeof *config->lines));
    memmove(config->lines + at + 1, config->lines + at, (config->n_lines - at) * sizeof *config->lines);
    config->lines[at] = (config_line){ .text = text, .key = key };
    config->n_lines++;
}

/*
 * clear_lines — forget every line.
 *
 * Inputs:
 *   config — the settings
 */
static void
clear_lines(shared_config *config)
{
    for (size_t i = 0; i < config->n_lines; i++) {
        free(config->lines[i].text);
        free(config->lines[i].key);
    }
    free(config->lines);
    config->lines   = NULL;
    config->n_lines = 0;
}

/*
 * find_key — the line that sets a key; the last one, when a hand edit has
 * left several, as GKeyFile has it.
 *
 * Inputs:
 *   config — the settings
 *   key    — the key
 *
 * Output:
 *   its index, or n_lines when it is not set.
 */
static size_t
find_key(const shared_config *config, const char *key)
{
    for (size_t i = config->n_lines; i > 0; i--) {
        if (config->lines[i - 1].key != NULL && strcmp(config->lines[i - 1].key, key) == 0) {
            return i - 1;
        }
    }
    return config->n_lines;
}

/*
 * escaped_line — a setting as the file spells it.
 *
 * Inputs:
 *   key, value — the setting
 *
 * Output:
 *   "key=value" with the value escaped (free).
 */
static char *
escaped_line(const char *key, const char *value)
{
    char *line    = need(malloc(strlen(key) + 1 + 2 * strlen(value) + 1));
    char *out     = line + sprintf(line, "%s=", key);
    bool  leading = true;

    for (const char *in = value; *in != '\0'; in++) {
        char escape = *in == '\n' ? 'n' : *in == '\r' ? 'r' : *in == '\\' ? '\\'
                    : leading && *in == ' ' ? 's' : leading && *in == '\t' ? 't' : '\0';
        leading = leading && (*in == ' ' || *in == '\t');
        if (escape != '\0') {
            *out++ = '\\';
            *out++ = escape;
        } else {
            *out++ = *in;
        }
    }
    *out = '\0';
    return line;
}

/*
 * unescaped — the value a line of the file spells.
 *
 * Inputs:
 *   text — what follows the "=" and the spaces after it
 *
 * Output:
 *   the value (free).
 */
static char *
unescaped(const char *text)
{
    char *value = need(malloc(strlen(text) + 1));
    char *out   = value;

    for (const char *in = text; *in != '\0'; in++) {
        const char *const escapes = "sntr\\";
        const char *const meaning = " \n\t\r\\";
        const char       *found   = *in == '\\' && in[1] != '\0' ? strchr(escapes, in[1]) : NULL;
        if (found != NULL) {
            *out++ = meaning[found - escapes];
            in++;
        } else {
            *out++ = *in;
        }
    }
    *out = '\0';
    return value;
}

/*
 * parse — take the file's text apart into lines.
 *
 * Inputs:
 *   config — the settings, with no lines yet
 *   text   — the whole file; changed in place
 *
 * Output:
 *   0 when it is a settings file, else the number of the first line that is
 *   not a comment, a group or a setting in one.
 */
static size_t
parse(shared_config *config, char *text)
{
    bool   in_a_group = false;       /* past the first [group]              */
    bool   in_ours    = false;
    size_t number     = 0;

    for (char *line = text, *next = NULL; line != NULL && *line != '\0'; line = next) {
        char *end = strchr(line, '\n');
        next = end != NULL ? end + 1 : NULL;
        if (end != NULL) {
            *end = '\0';
        }
        size_t len = strlen(line);
        if (len > 0 && line[len - 1] == '\r') {
            line[--len] = '\0';
        }
        number++;

        char       *key    = NULL;
        const char *start  = line + strspn(line, blanks);
        const char *equals = strchr(start, '=');
        if (*start == '[') {
            const char *close = strchr(start, ']');
            if (close == NULL) {
                return number;
            }
            in_a_group = true;
            in_ours    = strlen(config->group) == (size_t)(close - start - 1)
                      && strncmp(start + 1, config->group, (size_t)(close - start - 1)) == 0;
        } else if (*start != '\0' && *start != '#') {
            if (equals == NULL || equals == start || !in_a_group) {
                return number;
            }
            size_t key_len = (size_t)(equals - start);
            while (key_len > 0 && strchr(blanks, start[key_len - 1]) != NULL) {
                key_len--;
            }
            key = in_ours ? need(strndup(start, key_len)) : NULL;
        }
        insert_line(config, config->n_lines, need(strdup(line)), key);
    }
    return 0;
}

/*
 * read_file — a whole file as text.
 *
 * Inputs:
 *   path — the file
 *   text — receives its text (free); NULL on a failure
 *
 * Output:
 *   0, or the errno of the failure (EILSEQ for one with a zero byte in it).
 */
static int
read_file(const char *path, char **text)
{
    struct stat sb;
    int         error = 0;
    FILE       *file  = fopen(path, "r");

    *text = NULL;
    if (file == NULL) {
        return errno;
    }
    if (fstat(fileno(file), &sb) != 0) {
        error = errno;
    } else if (!S_ISREG(sb.st_mode)) {
        error = EFTYPE;
    } else {
        char  *buffer = need(malloc((size_t)sb.st_size + 1));
        size_t len    = fread(buffer, 1, (size_t)sb.st_size, file);
        buffer[len] = '\0';
        error = ferror(file) ? EIO : strlen(buffer) != len ? EILSEQ : 0;
        *text = buffer;
    }
    fclose(file);
    if (error != 0) {
        free(*text);
        *text = NULL;
    }
    return error;
}

/*
 * set_bad_aside — the file is there but is no settings file: keep it under
 * another name and start empty.
 *
 * Inputs:
 *   config — the settings
 *   why    — what is wrong with it
 */
static void
set_bad_aside(shared_config *config, const char *why)
{
    char *aside = NULL;

    clear_lines(config);
    if (asprintf(&aside, "%s.bad-%lld", config->path, (long long)time(NULL)) < 0) {
        abort();
    }
    config->read_only = rename(config->path, aside) != 0;
    int len = config->read_only
        ? asprintf(&config->problem, "%s could not be read (%s). Settings changed in this session are not saved.",
                   config->path, why)
        : asprintf(&config->problem, "%s could not be read (%s). It was kept as %s, and every setting starts "
                   "from its default.", config->path, why, aside);
    if (len < 0) {
        abort();
    }
    fprintf(stderr, "config: %s\n", config->problem);
    free(aside);
}

/*
 * write_all — write the settings to an open file and close it.
 *
 * Inputs:
 *   config — the settings
 *   fd     — the file, closed here
 *
 * Output:
 *   whether every byte is on the disk; errno says why not.
 */
static bool
write_all(const shared_config *config, int fd)
{
    FILE *file = fdopen(fd, "w");
    if (file == NULL) {
        close(fd);
        return false;
    }
    for (size_t i = 0; i < config->n_lines; i++) {
        fprintf(file, "%s\n", config->lines[i].text);
    }
    bool ok = fflush(file) == 0 && !ferror(file) && fsync(fd) == 0;
    return fclose(file) == 0 && ok;
}

/*
 * save — write the settings, unless they are held: to a new file, renamed
 * over the old one, so that a crash leaves one or the other whole.
 *
 * Inputs:
 *   config — the settings
 */
static void
save(shared_config *config)
{
    char        real[PATH_MAX];
    struct stat sb;

    config->unsaved = true;
    if (config->holds > 0 || config->read_only) {
        return;
    }
    config->unsaved = false;

    /* A link stays a link: the file it names is the one replaced.          */
    const char *target = realpath(config->path, real) != NULL ? real : config->path;
    mode_t      mode   = stat(target, &sb) == 0 ? sb.st_mode & 0777 : 0644;
    char       *temp   = NULL;
    if (asprintf(&temp, "%s.XXXXXX", target) < 0) {
        abort();
    }
    int fd = mkstemp(temp);
    if (fd >= 0) {
        fchmod(fd, mode);            /* not every kind of volume has modes  */
    }
    if (fd < 0 || !write_all(config, fd) || rename(temp, target) != 0) {
        fprintf(stderr, "config: cannot save %s: %s\n", config->path, strerror(errno));
        if (fd >= 0) {
            unlink(temp);
        }
    }
    free(temp);
}

/* shared_config_open — documented in shared_config.h.                      */
shared_config *
shared_config_open(const char *path, const char *group)
{
    shared_config *config = need(calloc(1, sizeof *config));
    char          *text   = NULL;
    char           why[64];

    config->path  = need(strdup(path));
    config->group = need(strdup(group));
    int error = read_file(path, &text);
    if (error != 0 && error != ENOENT) {
        set_bad_aside(config, strerror(error));
    } else if (error == 0) {
        size_t bad_line = parse(config, text);
        if (bad_line != 0) {
            snprintf(why, sizeof why, "line %zu is not a setting", bad_line);
            set_bad_aside(config, why);
        }
    }
    free(text);
    return config;
}

/* shared_config_close — documented in shared_config.h.                     */
void
shared_config_close(shared_config *config)
{
    if (config == NULL) {
        return;
    }
    clear_lines(config);
    free(config->path);
    free(config->group);
    free(config->problem);
    free(config);
}

/* shared_config_problem — documented in shared_config.h.                   */
const char *
shared_config_problem(const shared_config *config)
{
    return config->problem;
}

/* shared_config_get — documented in shared_config.h.                       */
char *
shared_config_get(const shared_config *config, const char *key)
{
    size_t at = config != NULL ? find_key(config, key) : 0;
    if (config == NULL || at == config->n_lines) {
        return NULL;
    }
    const char *text = strchr(config->lines[at].text, '=') + 1;
    text += strspn(text, blanks);
    return *text != '\0' ? unescaped(text) : NULL;
}

/* shared_config_set — documented in shared_config.h.                       */
void
shared_config_set(shared_config *config, const char *key, const char *value)
{
    if (config == NULL) {
        return;
    }
    size_t at   = find_key(config, key);
    char  *line = value != NULL ? escaped_line(key, value) : NULL;

    if (at < config->n_lines && line != NULL) {
        if (strcmp(config->lines[at].text, line) == 0) {
            free(line);
            return;
        }
        free(config->lines[at].text);
        config->lines[at].text = line;
    } else if (line != NULL) {
        /* After the group's last setting, or its heading; else in a new
         * group at the end.                                                */
        size_t after = 0;
        for (size_t i = 0; i < config->n_lines; i++) {
            const char *start = config->lines[i].text + strspn(config->lines[i].text, blanks);
            size_t      len   = strlen(config->group);
            if (config->lines[i].key != NULL
                || (start[0] == '[' && strncmp(start + 1, config->group, len) == 0 && start[1 + len] == ']')) {
                after = i + 1;
            }
        }
        if (after == 0) {
            char *heading = NULL;
            if (asprintf(&heading, "[%s]", config->group) < 0) {
                abort();
            }
            insert_line(config, config->n_lines, heading, NULL);
            after = config->n_lines;
        }
        insert_line(config, after, line, need(strdup(key)));
    } else if (at == config->n_lines) {
        return;                      /* removing what is not set            */
    } else {
        for (; at < config->n_lines; at = find_key(config, key)) {
            free(config->lines[at].text);
            free(config->lines[at].key);
            config->n_lines--;
            memmove(config->lines + at, config->lines + at + 1, (config->n_lines - at) * sizeof *config->lines);
        }
    }
    save(config);
}

/* shared_config_hold — documented in shared_config.h.                      */
void
shared_config_hold(shared_config *config)
{
    if (config != NULL) {
        config->holds++;
    }
}

/* shared_config_release — documented in shared_config.h.                   */
void
shared_config_release(shared_config *config)
{
    if (config != NULL && --config->holds == 0 && config->unsaved) {
        save(config);
    }
}
