#ifndef UTIL_H
#define UTIL_H

#include <stddef.h>
#include <stdint.h>

/* Convert string to lowercase in place. */
void str_lower(char *s);

/* Copy src to out, lowercase, stripping non-alphanumeric characters. */
void str_normalize(const char *src, char *out, size_t out_len);

/* Copy src to out, lowercase, letters only (no digits, no symbols). */
void str_letters_only(const char *src, char *out, size_t out_len);

/* Case-insensitive substring search. Returns 1 if needle found in haystack. */
int str_icontains(const char *haystack, const char *needle);

/* Expand leading ~ to the user's home directory. */
void path_expand(const char *path, char *out, size_t out_len);

/* Format byte count as human-readable string (e.g. "1.4 GB"). */
void format_bytes(int64_t bytes, char *buf, size_t len);

/* Recursively sum file sizes under path. Returns total bytes, 0 on error. */
int64_t dir_size(const char *path);

/*
 * shell_quote — render s as one single-quoted word for /bin/sh.
 *
 * Inputs:
 *   s       — any NUL-terminated string, must not be NULL
 *   out     — destination buffer
 *   out_len — size of out; 4 * strlen(s) + 3 is always enough
 *
 * Output:
 *   1 on success, 0 if out is too small (out is then left unusable, so the
 *   caller must skip the word rather than use it).
 */
int shell_quote(const char *s, char *out, size_t out_len);

/*
 * run_tool — run a program with its arguments as they are, with no shell in
 * between, so that no name can be taken for a command. Its error messages
 * are dropped.
 *
 * Inputs:
 *   argv    — the program (looked up in PATH), its arguments, then NULL
 *   out     — filled with the start of what it prints, NUL-terminated;
 *             NULL to drop it
 *   out_len — size of out
 *
 * Output:
 *   1 when it ran and exited with status 0, else 0.
 */
int run_tool(const char *const argv[], char *out, size_t out_len);

/* Print prompt and wait for y/n. Returns 1 if user confirms. */
int confirm(const char *prompt);

#endif /* UTIL_H */
