/*
 * high_scores.m — top HIGH_SCORE_COUNT winning scores. Each entry is a
 * dictionary { score, date, draw } in the "high_scores" default, best
 * first; an equal score never pushes out an earlier one.
 */
#import <AppKit/AppKit.h>

#import "high_scores.h"

static NSString *const high_scores_key = @"high_scores";

/*
 * load_scores — the stored entries, dropping anything malformed.
 *
 * Output:
 *   entries best first, at most HIGH_SCORE_COUNT.
 */
static NSArray<NSDictionary *> *
load_scores(void)
{
    NSArray *stored = [[NSUserDefaults standardUserDefaults] arrayForKey:high_scores_key];
    NSMutableArray<NSDictionary *> *scores = [NSMutableArray array];

    for (id entry in stored) {
        if ([entry isKindOfClass:[NSDictionary class]] && [entry[@"score"] isKindOfClass:[NSNumber class]] &&
            [entry[@"date"] isKindOfClass:[NSDate class]] && [entry[@"draw"] isKindOfClass:[NSNumber class]] &&
            scores.count < HIGH_SCORE_COUNT) {
            [scores addObject:entry];
        }
    }
    return scores;
}

/*
 * high_scores_record — add a winning score if it makes the table.
 *
 * Inputs:
 *   score      — final score, time bonus included
 *   draw_count — the game's draw mode, 1 or 3
 *
 * Output:
 *   its place, 1..HIGH_SCORE_COUNT, or 0 if it did not make the table.
 */
int
high_scores_record(int score, int draw_count)
{
    NSMutableArray<NSDictionary *> *scores = [load_scores() mutableCopy];
    NSUInteger place = 0;

    while (place < scores.count && [scores[place][@"score"] intValue] >= score) {
        place++;
    }
    if (place >= HIGH_SCORE_COUNT) {
        return 0;
    }
    [scores insertObject:@{ @"score" : @(score), @"date" : [NSDate date], @"draw" : @(draw_count) } atIndex:place];
    if (scores.count > HIGH_SCORE_COUNT) {
        [scores removeLastObject];
    }
    [[NSUserDefaults standardUserDefaults] setObject:scores forKey:high_scores_key];
    return (int)place + 1;
}

/*
 * high_scores_table — the leaderboard as centred text for the About panel:
 * a heading, then one line per place with score, date and draw mode, and a
 * dash for places not yet won.
 *
 * Output:
 *   the attributed text.
 */
NSAttributedString *
high_scores_table(void)
{
    NSArray<NSDictionary *> *scores = load_scores();
    NSMutableParagraphStyle *centred = [[NSMutableParagraphStyle alloc] init];
    NSDateFormatter *dates = [[NSDateFormatter alloc] init];
    NSNumberFormatter *numbers = [[NSNumberFormatter alloc] init];
    NSMutableString *lines = [NSMutableString string];

    centred.alignment = NSTextAlignmentCenter;
    dates.dateStyle = NSDateFormatterMediumStyle;
    dates.timeStyle = NSDateFormatterNoStyle;
    numbers.numberStyle = NSNumberFormatterDecimalStyle;
    for (NSUInteger i = 0; i < HIGH_SCORE_COUNT; i++) {
        if (i < scores.count) {
            NSDictionary *entry = scores[i];

            [lines appendFormat:@"\n%lu.  %@   %@   Draw %@", (unsigned long)i + 1,
                                [numbers stringFromNumber:entry[@"score"]], [dates stringFromDate:entry[@"date"]],
                                [entry[@"draw"] intValue] == 1 ? @"One" : @"Three"];
        } else {
            [lines appendFormat:@"\n%lu.  —", (unsigned long)i + 1];
        }
    }

    NSMutableAttributedString *table = [[NSMutableAttributedString alloc]
        initWithString:@"High Scores"
            attributes:@{
                NSFontAttributeName : [NSFont boldSystemFontOfSize:NSFont.smallSystemFontSize],
                NSParagraphStyleAttributeName : centred,
                NSForegroundColorAttributeName : NSColor.labelColor
            }];

    [table appendAttributedString:[[NSAttributedString alloc]
                                      initWithString:lines
                                          attributes:@{
                                              NSFontAttributeName : [NSFont monospacedDigitSystemFontOfSize:NSFont.smallSystemFontSize
                                                                                                    weight:NSFontWeightRegular],
                                              NSParagraphStyleAttributeName : centred,
                                              NSForegroundColorAttributeName : NSColor.labelColor
                                          }]];
    return table;
}
