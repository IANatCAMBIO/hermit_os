/*
 * board_view.h — the playing table: lays out the card views, turns clicks
 * and drags into moves, and owns the game state, score, clock and undo.
 */
#import <AppKit/AppKit.h>

@interface SolitaireBoardView : NSView

/* Status-bar label showing "Score: N   Time: N"; set by the window owner. */
@property (nonatomic, weak) NSTextField *status_label;

+ (NSSize)minimum_size;

- (IBAction)new_game:(id)sender;
- (IBAction)undo:(id)sender;
- (IBAction)draw_one:(id)sender;
- (IBAction)draw_three:(id)sender;

@end
