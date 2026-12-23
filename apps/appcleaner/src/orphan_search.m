/*
 * orphan_search.m — Scan for Orphan Files, up to the list to review.
 */
#import "orphan_search.h"

#import "app_inventory.h"
#import "claude_review.h"
#import "shared_progress.h"

/* Fewer installed apps than this means that listing them failed. With no
 * usable list every file on the disk looks unowned, so nothing is scanned
 * rather than offering to delete the user's Library. */
static const int min_apps = 10;

static const NSUInteger max_groups = 250;  /* put to Claude in one scan, the largest first */
static const NSUInteger batch_size = 25;   /* groups per request; see ask */

@implementation orphan_result
@end

/*
 * One search: its progress panel, and the clock shown while Claude works.
 * Its blocks keep it alive until it is done.
 */
@interface orphan_search : NSObject
@property (nonatomic, copy) void (^done)(orphan_result *result);
@property (nonatomic, strong) shared_progress *progress;
@property (nonatomic, copy) NSArray<delete_plan *> *plans;
@property (nonatomic, strong) NSTimer *clock;
@property (nonatomic, strong) NSDate *asked;
@property (nonatomic, assign) NSUInteger judged;
@property (nonatomic, assign) NSUInteger to_judge;
@end

/*
 * scan_reached — orphan_scan's progress callback.
 *
 * Inputs:
 *   where — path the scan has reached
 *   ctx   — the shared_progress
 * Output:
 *   1 to carry on, 0 to stop.
 */
static int
scan_reached(const char *where, void *ctx)
{
    return [(__bridge shared_progress *)ctx report:where] ? 1 : 0;
}

@implementation orphan_search

/*
 * finish: — take the panel down and hand the result over.
 *
 * Inputs:
 *   result — the result; dropped if the user cancelled meanwhile
 */
- (void)
finish:(orphan_result *)result
{
    BOOL cancelled = self.progress.cancelled;

    [self.clock invalidate];
    self.clock = nil;
    [self.progress close];
    self.done(cancelled ? [[orphan_result alloc] init] : result);
    self.done = nil;
}

/*
 * scan:ask_claude: — search the disk on a background queue.
 *
 * Inputs:
 *   sensitivity — SCAN_SENSITIVITY_*
 *   ask_claude  — whether the findings go to Claude
 */
- (void)
scan:(int)sensitivity ask_claude:(BOOL)ask_claude
{
    shared_progress *progress = self.progress;

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        int count = 0;
        app_info_t *apps = app_inventory_read(&count);
        orphan_list_t *found = count >= min_apps
            ? orphan_scan(apps, count, sensitivity, scan_reached, (__bridge void *)progress)
            : NULL;

        free(apps);
        dispatch_async(dispatch_get_main_queue(), ^{
            [self scanned:found ask_claude:ask_claude];
        });
    });
}

/*
 * scanned:ask_claude: — what the disk held is known.
 *
 * Inputs:
 *   found      — the scan's result, freed here; NULL if it did not run
 *   ask_claude — whether the findings go to Claude
 */
- (void)
scanned:(orphan_list_t *)found ask_claude:(BOOL)ask_claude
{
    orphan_result *result = [[orphan_result alloc] init];

    if (found == NULL) {
        result.problem = @"Could not list the installed applications";
        result.problem_detail =
            @"AppCleaner found almost no applications on this Mac, so it cannot tell which files are orphans and "
             "has not scanned. This usually means Spotlight indexing is turned off or still rebuilding: check "
             "System Settings ▸ Spotlight, then try again.";
        [self finish:result];
        return;
    }
    self.plans = plans_from_orphans(found);
    orphan_free(found);
    if (self.plans.count > 0 && ask_claude && !self.progress.cancelled) {
        [self ask];
        return;
    }
    result.plans = self.plans;
    [self finish:result];
}

/*
 * tick — rewrite the progress line, once a second. Claude Code prints nothing
 * until a request finishes, so a running clock is what tells a wait from a
 * hang.
 */
- (void)
tick
{
    NSInteger seconds = (NSInteger)(-self.asked.timeIntervalSinceNow);

    [self.progress set_status:[NSString stringWithFormat:@"Claude has answered for %lu of %lu group%s…  %ld:%02ld",
                                                         (unsigned long)self.judged, (unsigned long)self.to_judge,
                                                         self.to_judge == 1 ? "" : "s",
                                                         (long)(seconds / 60), (long)(seconds % 60)]];
}

/*
 * ask — put what the scan found to Claude Code before any of it is shown.
 *
 * The scan matches on filenames alone, which is enough to find candidates and
 * not enough to judge them: it cannot tell a dead app's preferences from a
 * live tool's credentials. Claude reads the same list and says, for each
 * group, which application it came from and whether it really is abandoned.
 *
 * In batches: one request for the lot would be a single silent wait of
 * several minutes, where a batch answers in well under one, which is what
 * lets the panel say how many groups have been judged.
 */
- (void)
ask
{
    NSArray<delete_plan *> *plans = self.plans;
    shared_progress *progress = self.progress;
    NSUInteger total = MIN(plans.count, max_groups);

    self.to_judge = total;
    self.asked = [NSDate date];
    self.clock = [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *timer) {
        [self tick];
    }];
    [self tick];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableDictionary<NSNumber *, NSDictionary *> *verdicts = [NSMutableDictionary dictionary];
        NSString *reason = nil;

        for (NSUInteger start = 0; start < total; start += batch_size) {
            NSRange batch = NSMakeRange(start, MIN(batch_size, total - start));
            NSDictionary<NSNumber *, NSDictionary *> *answer = claude_review_batch(plans, batch, progress, &reason);

            if (progress.cancelled || answer == nil) {
                break;   /* what earlier batches gave is kept; the rest go unjudged */
            }
            [verdicts addEntriesFromDictionary:answer];
            reason = nil;

            NSUInteger judged = NSMaxRange(batch);

            dispatch_async(dispatch_get_main_queue(), ^{
                self.judged = judged;
                [self tick];
            });
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [self judged:verdicts reason:reason];
        });
    });
}

/*
 * judged:reason: — apply Claude's reading. A group it says is still in use is
 * dropped outright rather than shown with a warning: a list the user has to
 * second-guess is worse than a shorter one. One it did not reach stands as
 * the scan found it, without a note.
 *
 * Inputs:
 *   verdicts — group index to its note and verdict; may be empty
 *   reason   — why Claude did not judge them all, or nil
 */
- (void)
judged:(NSDictionary<NSNumber *, NSDictionary *> *)verdicts reason:(NSString *)reason
{
    orphan_result *result = [[orphan_result alloc] init];
    NSMutableArray<delete_plan *> *kept = [NSMutableArray array];

    for (NSUInteger i = 0; i < self.plans.count; i++) {
        NSDictionary *verdict = verdicts[@(i)];

        if (verdict != nil && ![verdict[@"orphan"] boolValue]) {
            result.dropped++;
            continue;
        }
        self.plans[i].note = verdict[@"note"];
        [kept addObject:self.plans[i]];
    }
    result.plans = kept;
    if (reason.length > 0) {
        result.problem = verdicts.count > 0 ? @"Claude reviewed only part of the scan"
                                            : @"Showing the scan without Claude's review";
        result.problem_detail = reason;
    }
    [self finish:result];
}

@end

/*
 * orphan_search_run — see orphan_search.h.
 */
void
orphan_search_run(NSWindow *parent, int sensitivity, BOOL ask_claude, void (^done)(orphan_result *result))
{
    orphan_search *search = [[orphan_search alloc] init];

    search.done = done;
    search.progress = [[shared_progress alloc] init_with_headline:@"Looking for orphan files…"
                                                             symbol:@"doc.text.magnifyingglass"];
    [search.progress show_over:parent];
    [search scan:sensitivity ask_claude:ask_claude];
}
