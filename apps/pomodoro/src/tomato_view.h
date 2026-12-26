/*
 * tomato_view.h — the tomato timer in the window, the icon's in miniature.
 * Its marks are a second apart and turn past the pointer as time runs; the
 * first mark is zero, so in the last ten seconds they run out.
 */
#import <Cocoa/Cocoa.h>

@interface tomato_view : NSView

/* The seconds left, asked for whenever it is drawn. */
@property (nonatomic, copy) double (^seconds_left)(void);

/* Whether it turns; NO shows it standing still. */
@property (nonatomic) BOOL turning;

@end
