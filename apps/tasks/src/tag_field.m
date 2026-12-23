#import "tag_field.h"
#import "shared_look.h"
#import "shared_tag_popup.h"
#import "ui_util.h"

/*
 * tasks_has_tag_name — whether a name is among some tag names.
 * Inputs/output are documented in tag_field.h.
 */
BOOL
tasks_has_tag_name(NSArray<NSString *> *names, NSString *name)
{
    for (NSString *have in names) {
        if ([have caseInsensitiveCompare:name] == NSOrderedSame) return YES;
    }
    return NO;
}

/*
 * typed_tag_range — where the text being typed for the next tag is in the
 * field's editor: after the last token (a token is one attachment
 * character), to the end.
 *
 * Inputs:
 *   editor — the tag field's field editor
 *
 * Output:
 *   the range; empty when nothing is being typed.
 */
static NSRange
typed_tag_range(NSText *editor)
{
    NSString  *text = editor.string;
    NSRange    last = [text rangeOfString:@"￼" options:NSBackwardsSearch];
    NSUInteger from = last.location == NSNotFound ? 0 : NSMaxRange(last);
    return NSMakeRange(from, text.length - from);
}

@interface tasks_tag_field ()
@property (nonatomic, assign) TaskApp        *app;     /* borrowed                        */
@property (nonatomic, strong) SharedTagPopup *popup;   /* the tags offered; made on need  */
@end

@implementation tasks_tag_field

/*
 * init_with_app: — an empty one-line tag field.
 * Inputs/output are documented in tag_field.h.
 */
- (instancetype)
init_with_app:(TaskApp *)app
{
    self = [super initWithFrame:NSZeroRect];
    if (!self) return nil;

    _app                   = app;
    self.font              = [NSFont systemFontOfSize:shared_look_ui_font];
    self.bezelStyle        = NSTextFieldRoundedBezel;
    self.placeholderString = @"Add a tag";
    self.cell.wraps        = NO;
    self.cell.scrollable   = YES;
    [self setContentHuggingPriority:NSLayoutPriorityDefaultLow - 1
                     forOrientation:NSLayoutConstraintOrientationHorizontal];
    return self;
}

/*
 * becomeFirstResponder — take the keyboard with the caret after the last
 * token rather than every token selected, as a text field selects all when
 * tabbed into: the tags given stay, and typing starts the next one.
 *
 * Output:
 *   YES when the field took the keyboard.
 */
- (BOOL)
becomeFirstResponder
{
    if (![super becomeFirstResponder]) return NO;

    NSText *editor = [self currentEditor];
    if (editor != nil) editor.selectedRange = NSMakeRange(editor.string.length, 0);
    return YES;
}

/*
 * token_names — the field's tokens as names.
 * Output is documented in tag_field.h.
 */
- (NSArray<NSString *> *)
token_names
{
    NSMutableArray<NSString *> *names = [NSMutableArray array];

    for (id token in self.objectValue) {
        if ([token isKindOfClass:NSString.class]) [names addObject:token];
    }
    return names;
}

/*
 * tag_matches: — the existing tags offered for typed text.
 * Inputs/output are documented in tag_field.h.
 */
- (NSArray<NSString *> *)
tag_matches:(NSString *)typed
{
    NSArray<NSString *>        *have   = self.names_in_use();
    NSMutableArray<NSString *> *starts = [NSMutableArray array];
    NSMutableArray<NSString *> *inside = [NSMutableArray array];
    GPtrArray                  *tags   = task_db_tags(self.app->db, SHARED_TAGS_ALL);

    for (guint i = 0; i < tags->len; i++) {
        NSString *name  = tasks_string(((const shared_tag *)g_ptr_array_index(tags, i))->name);
        NSRange   found = [name rangeOfString:typed options:NSCaseInsensitiveSearch];
        if (found.location == NSNotFound || tasks_has_tag_name(have, name)) continue;
        [found.location == 0 ? starts : inside addObject:name];
    }
    task_ptr_array_free_tags(tags);
    NSArray<NSString *> *names = [starts arrayByAddingObjectsFromArray:inside];
    if (names.count > (NSUInteger)shared_look_tag_suggestions_max)
        names = [names subarrayWithRange:NSMakeRange(0, (NSUInteger)shared_look_tag_suggestions_max)];
    return names;
}

/*
 * update_popup — list the tags matching the text being typed, or take the
 * list away.
 */
- (void)
update_popup
{
    NSText   *editor = [self currentEditor];
    NSString *typed  = editor == nil ? @""
        : [[editor.string substringWithRange:typed_tag_range(editor)]
              stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (typed.length == 0) {
        [self.popup hide];
        return;
    }

    if (self.popup == nil) {
        self.popup = [[SharedTagPopup alloc] init];
        self.popup.starts_unselected = YES;
        __weak tasks_tag_field *ws = self;
        self.popup.chosen_handler = ^(NSString *name) { [ws choose_tag:name]; };
    }
    CGFloat bottom = self.isFlipped ? NSHeight(self.bounds) : 0;
    [self.popup show_names:[self tag_matches:typed]
                     under:NSMakeRect(0, bottom, 0, 0) of:self];
}

/*
 * hide_popup — take the list away.
 */
- (void)
hide_popup
{
    [self.popup hide];
}

/*
 * choose_tag: — an offered tag was chosen (clicked, or arrowed to and
 * Return): it replaces the typed text and becomes a token at once, as
 * Return would make it, and the cursor stays in the field for the next tag.
 *
 * Inputs:
 *   name — the tag's name
 */
- (void)
choose_tag:(NSString *)name
{
    NSText *editor = [self currentEditor];
    [self.popup hide];
    if (editor == nil) return;

    [editor replaceCharactersInRange:typed_tag_range(editor) withString:name];
    [editor doCommandBySelector:@selector(insertNewline:)];
}

/*
 * handle_command: — the keys of the list while it shows.
 * Inputs/output are documented in tag_field.h.
 */
- (BOOL)
handle_command:(SEL)command
{
    if (!self.popup.is_visible) return NO;

    if (command == @selector(moveDown:))        { [self.popup move_selection:+1]; return YES; }
    if (command == @selector(moveUp:))          { [self.popup move_selection:-1]; return YES; }
    if (command == @selector(cancelOperation:)) { [self.popup hide]; return YES; }

    NSString *offered = self.popup.selected_name;
    if (command != @selector(insertNewline:) || offered == nil) return NO;
    [self choose_tag:offered];
    return YES;
}

@end
