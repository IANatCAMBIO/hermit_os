#import <Cocoa/Cocoa.h>

#include "task_app.h"

/*
 * tag_field — the token field tags are typed into: the editor's Tags and
 * Settings' default tags.  Typing lists the existing tags that match
 * (SharedTagPopup); nothing in the list is preselected, so Return makes the
 * text as typed a tag, and an offered tag is chosen with the arrow keys and
 * Return, or a click.  Tabbing in puts the caret after the last tag rather
 * than selecting them all.
 *
 * The field only offers and edits names.  What a token MEANS is its
 * delegate's: tokenField:shouldAddObjects:atIndex: stores a new one, and
 * the delegate passes on the three text notifications below.
 *
 * Main thread only.
 */

/*
 * tasks_has_tag_name — whether a name is among some tag names, compared
 * case-insensitively, as the database compares them.
 *
 * Inputs:
 *   names — the names
 *   name  — the name looked for
 *
 * Output:
 *   YES when it is there.
 */
BOOL tasks_has_tag_name(NSArray<NSString *> *names, NSString *name);

@interface tasks_tag_field : NSTokenField

/* The tags already given, which are not offered again.  Must be set before
 * the field is edited. */
@property (nonatomic, copy) NSArray<NSString *> *(^names_in_use)(void);

/*
 * init_with_app: — an empty one-line tag field.
 *
 * Inputs:
 *   app — the application context, borrowed; its database has the tags
 *
 * Output:
 *   the field.
 */
- (instancetype)init_with_app:(TaskApp *)app;

/*
 * token_names — the field's tokens as names.  While the field is edited,
 * text not yet made a token is among them.
 *
 * Output:
 *   the names, in the field's order.
 */
- (NSArray<NSString *> *)token_names;

/*
 * tag_matches: — the existing tags offered for typed text: those whose name
 * starts with the text, then those containing it elsewhere, leaving out
 * names_in_use, at most shared_look_tag_suggestions_max.
 *
 * Inputs:
 *   typed — the text typed for this token, not empty
 *
 * Output:
 *   the names to offer.
 */
- (NSArray<NSString *> *)tag_matches:(NSString *)typed;

/*
 * update_popup — list the tags matching the text being typed, or take the
 * list away when there are none.  Call from controlTextDidChange:.
 */
- (void)update_popup;

/*
 * hide_popup — take the list away.  Call from controlTextDidEndEditing:.
 */
- (void)hide_popup;

/*
 * handle_command: — the keys of the list while it shows: Up and Down move
 * in it, Return takes the selected tag, Escape closes it.  Call from
 * control:textView:doCommandBySelector:.
 *
 * Inputs:
 *   command — the command the key means
 *
 * Output:
 *   YES when the command was handled here.
 */
- (BOOL)handle_command:(SEL)command;

@end
