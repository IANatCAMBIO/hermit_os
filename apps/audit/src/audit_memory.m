/*
 * audit_memory.m — what one audit has to know of those before it.
 */
#import "audit_memory.h"

#include <sys/stat.h>

@implementation claude_flag
@end

@implementation audit_memory {
    NSArray<issue *> *_found;                                   /* by the checks, at the last audit */
    NSMutableDictionary<NSString *, claude_flag *> *_flags;     /* by the finding's row_id          */
    NSMutableDictionary<NSString *, NSString *> *_listed;       /* titles by row_id, since then     */
}

/*
 * init — a memory of nothing.
 *
 * Output: the memory.
 */
- (instancetype)
init
{
    self = [super init];
    if (self != nil) {
        _found = @[];
        _flags = [NSMutableDictionary dictionary];
        _listed = [NSMutableDictionary dictionary];
    }
    return self;
}

/* ── Stored ─────────────────────────────────────────────────────────────── */

/*
 * text_in — a text of what was stored.
 *
 * Inputs:
 *   row — a dictionary
 *   key — the text's key
 *
 * Output: the text, or nil if there is none.
 */
static NSString *
text_in(NSDictionary *row, NSString *key)
{
    return [row[key] isKindOfClass:NSString.class] ? row[key] : nil;
}

/*
 * level_in — a level of what was stored.
 *
 * Inputs:
 *   row  — a dictionary
 *   key  — the level's key
 *   most — the highest there is
 *
 * Output: the level, 0 to most.
 */
static NSInteger
level_in(NSDictionary *row, NSString *key, NSInteger most)
{
    return [row[key] isKindOfClass:NSNumber.class] ? MAX(0, MIN(most, [row[key] integerValue])) : 0;
}

/*
 * text — see audit_memory.h.
 */
- (NSString *)
text
{
    NSMutableArray<NSDictionary *> *found = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSDictionary *> *flags = [NSMutableDictionary dictionary];
    NSData *json;

    for (issue *entry in _found) {
        if (!entry.guarded) {
            NSMutableDictionary *row = [@{ @"row" : entry.row_id, @"severity" : @(entry.severity), @"title" : entry.title,
                                           @"found" : entry.found, @"why" : entry.why, @"fix" : entry.fix } mutableCopy];

            row[@"path"] = entry.path;
            row[@"basis"] = entry.basis;
            [found addObject:row];
        }
    }
    for (NSString *row_id in _flags) {
        claude_flag *flag = _flags[row_id];
        NSMutableDictionary *row = [@{ @"value" : flag.value, @"level" : @(flag.level), @"note" : flag.note } mutableCopy];

        row[@"why"] = flag.why;
        row[@"fix"] = flag.fix;
        flags[row_id] = row;
    }
    json = [NSJSONSerialization dataWithJSONObject:@{ @"found" : found, @"flags" : flags, @"listed" : _listed }
                                           options:NSJSONWritingSortedKeys error:nil];
    return [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding];
}

/*
 * recall: — see audit_memory.h.
 */
- (void)
recall:(NSString *)stored
{
    NSData *bytes = [stored dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *all = bytes != nil ? [NSJSONSerialization JSONObjectWithData:bytes options:0 error:nil] : nil;
    NSMutableArray<issue *> *found = [NSMutableArray array];
    NSDictionary *flags, *listed;

    if (![all isKindOfClass:NSDictionary.class]) {
        return;
    }
    for (NSDictionary *row in [all[@"found"] isKindOfClass:NSArray.class] ? all[@"found"] : @[]) {
        issue *entry = [[issue alloc] init];

        if (![row isKindOfClass:NSDictionary.class]) {
            continue;
        }
        entry.row_id = text_in(row, @"row");
        entry.severity = level_in(row, @"severity", issue_high);
        entry.title = text_in(row, @"title");
        entry.found = text_in(row, @"found");
        entry.why = text_in(row, @"why");
        entry.fix = text_in(row, @"fix");
        entry.path = text_in(row, @"path");
        entry.basis = text_in(row, @"basis");
        if (entry.row_id != nil && entry.title != nil && entry.found != nil && entry.why != nil && entry.fix != nil) {
            [found addObject:entry];
        }
    }
    _found = found;
    flags = [all[@"flags"] isKindOfClass:NSDictionary.class] ? all[@"flags"] : @{};
    for (NSString *row_id in flags) {
        NSDictionary *row = [flags[row_id] isKindOfClass:NSDictionary.class] ? flags[row_id] : @{};
        claude_flag *flag = [[claude_flag alloc] init];

        flag.value = text_in(row, @"value");
        flag.level = level_in(row, @"level", advice_problem);
        flag.note = text_in(row, @"note");
        flag.why = text_in(row, @"why");
        flag.fix = text_in(row, @"fix");
        if (flag.value != nil && flag.note != nil && flag.level >= advice_check) {
            _flags[row_id] = flag;
        }
    }
    listed = [all[@"listed"] isKindOfClass:NSDictionary.class] ? all[@"listed"] : @{};
    for (NSString *row_id in listed) {
        _listed[row_id] = text_in(listed, row_id);
    }
}

/* ── What the checks found ──────────────────────────────────────────────── */

/*
 * subject — the row_id of the finding an issue is about: its first two parts.
 *
 * Inputs:
 *   row_id — the issue's
 *
 * Output: the finding's.
 */
static NSString *
subject(NSString *row_id)
{
    NSArray<NSString *> *parts = [row_id componentsSeparatedByString:@"\t"];

    return [[parts subarrayWithRange:NSMakeRange(0, MIN(parts.count, 2u))] componentsJoinedByString:@"\t"];
}

/*
 * was_missed — whether an issue is not found any more only because the audit
 * could not look.
 *
 * Inputs:
 *   entry  — the issue
 *   unseen — what it could not look at
 *   there  — the values of what the helper sees, by row_id
 *
 * Output: YES if so.
 */
static BOOL
was_missed(issue *entry, NSArray<NSString *> *unseen, NSDictionary<NSString *, NSString *> *there)
{
    struct stat info;

    for (NSString *row_id in unseen) {
        if ([entry.row_id isEqualToString:row_id] || [entry.row_id hasPrefix:[row_id stringByAppendingString:@"\t"]]) {
            return YES;
        }
    }
    /* The helper does not list a file that is there: it could not read the
     * folder. */
    return entry.path != nil && there[subject(entry.row_id)] == nil && lstat(entry.path.fileSystemRepresentation, &info) == 0;
}

/*
 * keep:unseen:findings: — see audit_memory.h.
 */
- (NSArray<issue *> *)
keep:(NSArray<issue *> *)found unseen:(NSArray<NSString *> *)unseen findings:(NSArray<finding *> *)findings
{
    NSMutableDictionary<NSString *, issue *> *all = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSString *> *there = [NSMutableDictionary dictionary];

    for (finding *entry in findings) {
        there[entry.row_id] = entry.current;
    }
    for (issue *entry in found) {
        all[entry.row_id] = entry;
    }
    for (issue *before in _found) {
        issue *now = all[before.row_id];

        if (now == nil) {
            before.carried = was_missed(before, unseen, there);
            all[before.row_id] = before.carried ? before : nil;
        } else if (now.unread && !before.unread && before.basis != nil &&
                   [before.basis isEqualToString:there[subject(before.row_id)]]) {
            /* Read before, and the file is the same by its hash. */
            before.carried = NO;
            all[before.row_id] = before;
        }
    }
    _found = [all.allValues sortedArrayUsingDescriptors:@[
        [NSSortDescriptor sortDescriptorWithKey:@"severity" ascending:NO],
        [NSSortDescriptor sortDescriptorWithKey:@"title" ascending:YES],
        [NSSortDescriptor sortDescriptorWithKey:@"row_id" ascending:YES] ]];
    return _found;
}

/* ── What Claude raised ─────────────────────────────────────────────────── */

/*
 * flag_for: — see audit_memory.h.
 */
- (claude_flag *)
flag_for:(finding *)entry
{
    claude_flag *flag = _flags[entry.row_id];
    BOOL same = [flag.value isEqualToString:entry.current];

    if (entry.advice_level >= advice_check && (!same || entry.advice_level > flag.level)) {
        flag = [[claude_flag alloc] init];
        flag.value = entry.current;
        flag.level = entry.advice_level;
        flag.note = entry.advice;
    } else if (entry.advice_level == advice_fine && !same) {
        flag = nil;
    }
    self.flags_changed = self.flags_changed || flag != _flags[entry.row_id];
    _flags[entry.row_id] = flag;
    return flag;
}

/*
 * forget_gone: — see audit_memory.h.
 */
- (void)
forget_gone:(NSArray<finding *> *)findings
{
    NSMutableSet<NSString *> *there = [NSMutableSet set];

    for (finding *entry in findings) {
        if (entry.current != nil) {
            [there addObject:entry.row_id];
        }
    }
    for (NSString *row_id in _flags.allKeys) {
        if (![there containsObject:row_id]) {
            _flags[row_id] = nil;
        }
    }
}

/* ── What was resolved ──────────────────────────────────────────────────── */

/*
 * note: — see audit_memory.h.
 */
- (void)
note:(NSArray<issue *> *)issues
{
    for (issue *entry in issues) {
        _listed[entry.row_id] = entry.title;
    }
}

/*
 * settle: — see audit_memory.h.  What Claude raised, or a change, may be
 * listed as something else about the same item now: that is not resolved.
 */
- (NSArray<NSString *> *)
settle:(NSArray<issue *> *)issues
{
    NSMutableSet<NSString *> *rows = [NSMutableSet set], *subjects = [NSMutableSet set];
    NSMutableArray<NSString *> *titles = [NSMutableArray array];

    for (issue *entry in issues) {
        [rows addObject:entry.row_id];
        [subjects addObject:subject(entry.row_id)];
    }
    for (NSString *row_id in _listed) {
        NSString *about = subject(row_id);
        BOOL whole = [row_id isEqualToString:about] || [row_id isEqualToString:[about stringByAppendingString:@"\tchange"]];

        if (![rows containsObject:row_id] && !(whole && [subjects containsObject:about])) {
            [titles addObject:_listed[row_id]];
        }
    }
    [_listed removeAllObjects];
    [self note:issues];
    return [titles sortedArrayUsingSelector:@selector(compare:)];
}

@end
