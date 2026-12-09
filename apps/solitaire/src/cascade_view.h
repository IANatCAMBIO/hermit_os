/*
 * cascade_view.h — the Microsoft Solitaire win animation: cards leave the
 * foundations one at a time and bounce off the bottom of the table, leaving
 * a trail of copies behind them.
 */
#import <AppKit/AppKit.h>

#include "game.h"

@interface SolitaireCascadeView : NSView

- (instancetype)initWithFrame:(NSRect)frame
                        cards:(const int *)cards
                       frames:(const NSRect *)frames
                        count:(int)count
                     launched:(void (^)(int card))launched;
- (void)stop;

@end
