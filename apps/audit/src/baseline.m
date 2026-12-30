/*
 * baseline.m — what the user approved, and how the Mac differs from it.
 */
#import "baseline.h"

#import "approver.h"

#include "identity.h"
#include "shared_db.h"

static NSString *const approved_word = @"approved";

@implementation finding

/*
 * change — see baseline.h.
 */
- (NSString *)
change
{
    if (!self.changed) {
        return @"";
    }
    return self.approved == nil ? @"New" : self.current == nil ? @"Gone" : @"Changed";
}

@end

@implementation baseline
@end

/*
 * audit_error — see baseline.h.
 */
NSError *
audit_error(NSString *text)
{
    return [NSError errorWithDomain:@AUDIT_BUNDLE_ID code:1 userInfo:@{ NSLocalizedDescriptionKey : text ?: @"" }];
}

/* ── Comparing ──────────────────────────────────────────────────────────── */

/*
 * read_records — records as findings, by their row_id.
 *
 * Inputs:
 *   records — the text; nil for none
 *   now     — YES for the current state, NO for the approved one
 *   into    — the findings so far, added to
 *   order   — their row_ids in order, added to
 */
static void
read_records(NSString *records, BOOL now, NSMutableDictionary<NSString *, finding *> *into,
             NSMutableArray<NSString *> *order)
{
    for (NSString *line in [records componentsSeparatedByString:@"\n"]) {
        NSArray<NSString *> *fields = [line componentsSeparatedByString:@"\t"];
        NSString *row_id;
        finding *entry;

        if (fields.count != 3) {
            continue;
        }
        row_id = [NSString stringWithFormat:@"%@\t%@", fields[0], fields[1]];
        entry = into[row_id];
        if (entry == nil) {
            entry = [[finding alloc] init];
            entry.row_id = row_id;
            entry.kind = fields[0];
            entry.name = fields[1];
            into[row_id] = entry;
            [order addObject:row_id];
        }
        if (now) {
            entry.current = fields[2];
        } else {
            entry.approved = fields[2];
        }
    }
}

/*
 * matters — whether a difference is a change to tell of.
 *
 * Inputs:
 *   entry — the finding
 *
 * Output: YES if so.
 */
static BOOL
matters(finding *entry)
{
    if (entry.approved != nil && entry.current != nil) {
        return ![entry.approved isEqualToString:entry.current];
    }
    if ([entry.kind isEqualToString:@"app"]) {
        return NO;
    }
    return entry.approved != nil || ![entry.kind isEqualToString:@"program"];
}

/*
 * baseline_findings — see baseline.h.
 */
NSArray<finding *> *
baseline_findings(NSString *approved, NSString *current)
{
    NSMutableDictionary<NSString *, finding *> *entries = [NSMutableDictionary dictionary];
    NSMutableArray<NSString *> *order = [NSMutableArray array];
    NSMutableArray<finding *> *findings = [NSMutableArray array];

    read_records(current, YES, entries, order);
    read_records(approved, NO, entries, order);
    for (NSString *row_id in order) {
        entries[row_id].changed = approved != nil && matters(entries[row_id]);
        [findings addObject:entries[row_id]];
    }
    return findings;
}

/* ── The database ───────────────────────────────────────────────────────── */

/*
 * open_database — a connection to the shared database.
 *
 * Inputs:
 *   why — receives the reason on failure
 *
 * Output: the connection (shared_db_close it), or NULL.
 */
static shared_db *
open_database(NSString **why)
{
    char *error = NULL, *path = shared_db_path(&error);
    shared_db *db = path != NULL ? shared_db_open_existing(path, &error) : NULL;

    if (db == NULL) {
        *why = error != NULL ? @(error) : @"The shared database cannot be opened.";
    }
    free(path);
    free(error);
    return db;
}

/*
 * baseline_setting — see baseline.h.
 */
BOOL
baseline_setting(const char *name, NSString **found, NSString **why)
{
    shared_db *db = open_database(why);
    char *value = NULL, *error = NULL;
    int status;

    *found = nil;
    if (db == NULL) {
        return NO;
    }
    status = shared_settings_get(db, name, &value, &error);
    if (status > 0) {
        *found = [NSString stringWithUTF8String:value] ?: @"";
    } else if (status < 0) {
        *why = @(error != NULL ? error : "The shared database cannot be read.");
    }
    free(value);
    free(error);
    shared_db_close(db);
    return status >= 0;
}

/*
 * baseline_set_setting — see baseline.h.
 */
BOOL
baseline_set_setting(const char *name, NSString *value, NSError **error)
{
    NSString *why = nil;
    shared_db *db = open_database(&why);
    char *text = NULL;
    BOOL ok = db != NULL && shared_settings_set(db, name, value.UTF8String, &text) == 0;

    if (!ok) {
        *error = audit_error(why ?: @(text != NULL ? text : "The shared database cannot be written."));
    }
    free(text);
    if (db != NULL) {
        shared_db_close(db);
    }
    return ok;
}

/*
 * baseline_text — see baseline.h.
 */
NSData *
baseline_text(NSString *records, NSDate *when)
{
    return [[NSString stringWithFormat:@"%@\t%lld\n%@", approved_word, (long long)when.timeIntervalSince1970, records]
        dataUsingEncoding:NSUTF8StringEncoding];
}

/*
 * baseline_save — see baseline.h.
 */
BOOL
baseline_save(NSData *text, NSData *signature, NSError **error)
{
    NSString *signed_text = [[NSString alloc] initWithData:text encoding:NSUTF8StringEncoding];

    return baseline_set_setting(SHARED_SETTING_AUDIT_BASELINE,
                                [NSString stringWithFormat:@"%@\n%@",
                                                           [signature base64EncodedStringWithOptions:0], signed_text],
                                error);
}

/*
 * baseline_load — see baseline.h.
 */
baseline_result
baseline_load(NSString *key, baseline **into, NSString **why)
{
    NSString *value = nil, *text, *first;
    NSArray<NSString *> *fields;
    NSData *signature;
    NSRange end;

    if (!baseline_setting(SHARED_SETTING_AUDIT_BASELINE, &value, why)) {
        return baseline_unreadable;
    }
    if (key.length == 0) {
        return value == nil ? baseline_none : baseline_forged;
    }
    end = [value rangeOfString:@"\n"];
    if (value == nil || end.location == NSNotFound) {
        return baseline_forged;
    }
    text = [value substringFromIndex:NSMaxRange(end)];
    signature = [[NSData alloc] initWithBase64EncodedString:[value substringToIndex:end.location] options:0];
    if (signature == nil || !approver_verify([text dataUsingEncoding:NSUTF8StringEncoding], signature, key)) {
        return baseline_forged;
    }
    end = [text rangeOfString:@"\n"];
    first = end.location != NSNotFound ? [text substringToIndex:end.location] : @"";
    fields = [first componentsSeparatedByString:@"\t"];
    if (fields.count != 2 || ![fields[0] isEqualToString:approved_word]) {
        return baseline_forged;
    }
    *into = [[baseline alloc] init];
    (*into).approved_at = [NSDate dateWithTimeIntervalSince1970:fields[1].doubleValue];
    (*into).records = [text substringFromIndex:NSMaxRange(end)];
    return baseline_good;
}
