/*
 * high_scores.h — the top winning scores, kept in the user defaults.
 */
#import <Foundation/Foundation.h>

#define HIGH_SCORE_COUNT 3

int high_scores_record(int score, int draw_count);
NSAttributedString *high_scores_table(void);
