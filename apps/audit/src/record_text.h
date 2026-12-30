/*
 * record_text.h — the text the helper sends and logs: a record is a line of
 * fields with a tab between them.  In a field, control characters and % are
 * written %XX, so a file's name cannot forge a field or a line.
 */
#ifndef AUDIT_RECORD_TEXT_H
#define AUDIT_RECORD_TEXT_H

#include <stddef.h>

/* Text that grows.  Starts as { 0 }; free(bytes) when done. */
typedef struct {
    char *bytes;            /* NUL-terminated once something was added */
    size_t length;
    size_t room;
} record_text;

/*
 * record_text_add — append a record.
 *
 * Inputs:
 *   text   — the text; the program ends if memory runs out, for launchd to
 *            start it again
 *   fields — the fields, unescaped
 *   count  — how many, at least 1
 */
void record_text_add(record_text *text, const char *const *fields, size_t count);

/* RECORD_ADD(text, "file", path, value) — record_text_add with the fields
 * listed. */
#define RECORD_ADD(text, ...)                                                       \
    record_text_add((text), (const char *const[]){ __VA_ARGS__ },                   \
                    sizeof((const char *const[]){ __VA_ARGS__ }) / sizeof(char *))

#endif /* AUDIT_RECORD_TEXT_H */
