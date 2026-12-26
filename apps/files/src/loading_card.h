/*
 * loading_card.h — the small card over a pane's file list that says which
 * folder is still being read, so a slow folder never looks like a click
 * that was ignored.
 */
#ifndef LOADING_CARD_H
#define LOADING_CARD_H

#import <Cocoa/Cocoa.h>

@interface loading_card : NSBox

/*
 * init_over: — adds a hidden card to a view, centred in it.
 *
 * Inputs:
 *   view — the pane; it keeps the card
 *
 * Output: the card.
 */
- (instancetype)init_over:(NSView *)view;

/*
 * show_text: — shows the card with a turning spinner, or hides it.
 *
 * Inputs:
 *   text — what is being waited for; nil hides the card
 */
- (void)show_text:(NSString *)text;

@end

#endif
