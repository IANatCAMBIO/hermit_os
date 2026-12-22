#ifndef SCAN_H
#define SCAN_H

#include "apps.h"
#include <stddef.h>
#include <stdint.h>

#define SCAN_SENSITIVITY_STRICT   1
#define SCAN_SENSITIVITY_ENHANCED 2
#define SCAN_SENSITIVITY_DEEP     3

#define SCAN_TOKEN_MAX 256

typedef struct {
    char path[APP_MAX_PATH];
    int64_t size;
    int sure; /* 1: named exactly for the app or carrying its whole bundle ID;
               * 0: a partial, company or team-ID match, or a name another
               * installed app has too, so it may well be another app's */
} leftover_t;

typedef struct {
    leftover_t *items;
    int count;
    int capacity;
    int64_t total_size;
} leftover_list_t;

/*
 * app_fingerprint_t — the match tokens derived from one app's metadata.  Every
 * token is lowercase with the separators removed, so a directory entry's own
 * token (see scan_name_token) can be compared against it directly.
 */
typedef struct {
    char normalized_name[SCAN_TOKEN_MAX]; /* "rectangle" */
    char letters_only[SCAN_TOKEN_MAX];    /* "bartender" from "Bartender 6" */
    char bundle_tail[SCAN_TOKEN_MAX];     /* last two components joined: "knollsoftrectangle" */
    char company[SCAN_TOKEN_MAX];         /* middle component: "knollsoft" */
    char full_bundle[SCAN_TOKEN_MAX];     /* all components joined: "comknollsoftrectangle" */
    char team_id[64];                     /* code signing team ID, lowercase */
} app_fingerprint_t;

/*
 * scan_fingerprint — derive all match tokens from an app's metadata.
 *
 * Inputs:
 *   app         — the app to fingerprint; name and bundle_id may be empty
 *   fp          — filled in, fully overwritten
 *   sensitivity — SCAN_SENSITIVITY_*; team_id is only read at
 *                 SCAN_SENSITIVITY_DEEP, because it costs one codesign call
 *                 per app.  Every other token is free, so a caller that
 *                 fingerprints many apps can build at ENHANCED and still
 *                 match at DEEP, giving up only team-ID matches.
 *
 * Output:
 *   none.
 */
void scan_fingerprint(const app_info_t *app, app_fingerprint_t *fp, int sensitivity);

/*
 * scan_name_base — copy raw_name with a trailing well-known extension
 * (".plist", ".savedState", ".bom" and the like) removed.
 *
 * Inputs:
 *   raw_name    — entry name as readdir reported it, must not be NULL
 *   out/out_len — output buffer
 *
 * Output:
 *   none.
 */
void scan_name_base(const char *raw_name, char *out, size_t out_len);

/*
 * scan_name_token — reduce a directory entry's name to its match token: a
 * well-known trailing extension removed, then lowercased, keeping only
 * alphanumerics.
 *
 * Inputs:
 *   raw_name    — entry name as readdir reported it, must not be NULL
 *   out/out_len — output buffer
 *
 * Output:
 *   none.  out is "" for a name with no alphanumerics at all.
 */
void scan_name_token(const char *raw_name, char *out, size_t out_len);

/*
 * scan_name_matches — test whether a directory entry belongs to an app.
 *
 * Inputs:
 *   raw_name    — entry name as readdir reported it (extension included)
 *   fp          — the app's fingerprint
 *   sensitivity — SCAN_SENSITIVITY_*: exact tokens only, substrings too, or
 *                 also the company component and code-signing team ID
 *
 * Output:
 *   1 if the entry matches the app, 0 otherwise.  A name with no
 *   alphanumerics never matches.
 */
int scan_name_matches(const char *raw_name, const app_fingerprint_t *fp, int sensitivity);

/*
 * scan_name_protected — whether an entry is never anybody's leftover: macOS's
 * own (com.apple.*, group containers included) and the folder in which the
 * Hermit OS apps share one database and its backups.
 *
 * Inputs:
 *   name — entry name as readdir reported it, must not be NULL
 *
 * Output:
 *   1 if it must not be offered for deletion, 0 otherwise.
 */
int scan_name_protected(const char *name);

/*
 * scan_leftovers — find files/dirs associated with an app across known
 * locations.  Entries directly in a location are matched at the sensitivity
 * asked for; those one folder down only by the app's whole bundle ID, because
 * "Notes" inside another app's folder is that app's.  Links are matched but
 * never followed.  Protected names (scan_name_protected) and files that carry
 * another installed app's bundle ID are left out.
 *
 * Inputs:
 *   app         — the app to scan for
 *   installed   — the apps on this Mac, app itself allowed; NULL for none
 *   count       — number of entries in installed
 *   sensitivity — SCAN_SENSITIVITY_{STRICT,ENHANCED,DEEP}
 * Output: heap-allocated leftover_list_t; caller must call scan_free().
 */
leftover_list_t *scan_leftovers(const app_info_t *app, const app_info_t *installed, int count,
                                int sensitivity);

/*
 * scan_free — release memory from scan_leftovers.
 */
void scan_free(leftover_list_t *list);

#endif /* SCAN_H */
