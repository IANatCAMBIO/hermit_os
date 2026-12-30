/*
 * record_text.c — records as text.
 */
#include "record_text.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/*
 * make_room — have room for more bytes and a NUL.
 *
 * Inputs:
 *   text — the text
 *   more — how many bytes
 */
static void
make_room(record_text *text, size_t more)
{
    if (text->length + more < text->room) {
        return;
    }
    text->room = 2 * (text->length + more) + 256;
    text->bytes = realloc(text->bytes, text->room);
    if (text->bytes == NULL) {
        abort();
    }
}

/*
 * record_text_add — see record_text.h.
 */
void
record_text_add(record_text *text, const char *const *fields, size_t count)
{
    for (size_t i = 0; i < count; i++) {
        make_room(text, 3 * strlen(fields[i]) + 1);
        for (const unsigned char *c = (const unsigned char *)fields[i]; *c != '\0'; c++) {
            if (*c < 0x20 || *c == 0x7f || *c == '%') {
                text->length += (size_t)snprintf(text->bytes + text->length, 4, "%%%02X", *c);
            } else {
                text->bytes[text->length++] = (char)*c;
            }
        }
        text->bytes[text->length++] = i + 1 < count ? '\t' : '\n';
    }
    text->bytes[text->length] = '\0';
}
