/*
 * rule_panels.m — see rule_panels.h.
 */
#import "rule_panels.h"

#import "rule_form.h"
#import "rule_text.h"
#import "shared_tool_panel.h"
#import "shared_ui.h"

#include "look.h"

/*
 * form_grid — see rule_panels.h.
 */
NSGridView *
form_grid(NSArray<NSString *> *labels, NSArray<NSView *> *views, CGFloat label_w)
{
    NSGridView *grid = [NSGridView gridViewWithNumberOfColumns:2 rows:0];

    for (NSUInteger i = 0; i < labels.count; i++) {
        NSTextField *label = [NSTextField labelWithString:labels[i]];

        label.textColor = NSColor.secondaryLabelColor;
        [grid addRowWithViews:@[ label, views[i] ]];
    }
    grid.translatesAutoresizingMaskIntoConstraints = NO;
    grid.rowAlignment = NSGridRowAlignmentFirstBaseline;
    grid.rowSpacing = look_form_gap;
    grid.columnSpacing = look_form_gap;
    [grid columnAtIndex:0].width = label_w;
    [grid columnAtIndex:0].xPlacement = NSGridCellPlacementTrailing;
    return grid;
}

/*
 * rule_editor — the fields' owner: the targets of its buttons.  The panel's
 * handler keeps it.
 */
@interface rule_editor : NSObject

@property (nonatomic, strong, readonly) NSView *view;
@property (nonatomic, strong, readonly) NSTextField *program;

/*
 * init_with_rule: — the fields.
 *
 * Inputs:
 *   rule — the rule to fill them from, or nil
 *
 * Output:
 *   the editor.
 */
- (instancetype)init_with_rule:(Rule *)rule;

/*
 * info: — the rule the fields make.
 *
 * Inputs:
 *   problem — receives what is wrong with them
 *
 * Output:
 *   the rule (rule_form.h), or nil.
 */
- (NSDictionary *)info:(NSString **)problem;

@end

@implementation rule_editor {
    NSTextField *_address;
    NSTextField *_port;
    NSButton *_regex;
    NSButton *_allow;
    NSButton *_block;
}

/*
 * init_with_rule: — see above.
 */
- (instancetype)
init_with_rule:(Rule *)rule
{
    NSButton *choose = [NSButton buttonWithTitle:@"Choose…" target:self action:@selector(choose_program:)];
    CGFloat field_w = look_form_w - look_form_label_w - look_form_gap;
    NSStackView *program_row;
    NSStackView *action_row;
    BOOL allow = rule != nil && rule.action.integerValue == RULE_STATE_ALLOW;

    self = [super init];
    if (self == nil) {
        return nil;
    }
    choose.target = self;
    _program = [NSTextField textFieldWithString:rule.path ?: @""];
    _program.placeholderString = @"A program, app or folder; or * for all";
    _program.lineBreakMode = NSLineBreakByTruncatingMiddle;
    _address = [NSTextField textFieldWithString:[rule.endpointAddr isEqualToString:VALUE_ANY]
                                                    ? @"" : rule.endpointAddr ?: @""];
    _address.placeholderString = @"Any; or example.com, *.example.com, 10.0.0.0/8";
    _port = [NSTextField textFieldWithString:[rule.endpointPort isEqualToString:VALUE_ANY]
                                                 ? @"" : rule.endpointPort ?: @""];
    _port.placeholderString = @"Any";
    _regex = [NSButton checkboxWithTitle:@"The address is a regular expression" target:nil action:NULL];
    _regex.state = rule.isEndpointAddrRegex == EndpointTypeRegex ? NSControlStateValueOn : NSControlStateValueOff;
    _allow = [NSButton radioButtonWithTitle:@"Allow" target:self action:@selector(action_chosen:)];
    _block = [NSButton radioButtonWithTitle:@"Block" target:self action:@selector(action_chosen:)];
    [self action_chosen:allow ? _allow : _block];

    program_row = [NSStackView stackViewWithViews:@[ _program, choose ]];
    program_row.spacing = look_form_gap;
    action_row = [NSStackView stackViewWithViews:@[ _allow, _block ]];
    action_row.spacing = look_form_gap * 2;
    [program_row.widthAnchor constraintEqualToConstant:field_w].active = YES;
    [_address.widthAnchor constraintEqualToConstant:field_w].active = YES;
    [_port.widthAnchor constraintEqualToConstant:look_port_w].active = YES;
    _view = form_grid(@[ @"Program", @"Address", @"", @"Port", @"Action" ],
                      @[ program_row, _address, _regex, _port, action_row ], look_form_label_w);
    return self;
}

/*
 * action_chosen: — Allow or Block.
 *
 * Inputs:
 *   sender — the one
 */
- (void)
action_chosen:(NSButton *)sender
{
    shared_ui_select_radio(@[ _allow, _block ], sender);
}

/*
 * choose_program: — Choose…: pick the program in a file panel.
 *
 * Inputs:
 *   sender — the button
 */
- (void)
choose_program:(id)sender
{
    NSTextField *field = _program;

    shared_ui_pick_path(SharedPickOpenFile, @"Choose the program the rule is for", @"Choose", nil, @"/Applications",
                        nil, ^(NSString *path) {
        if (path != nil) {
            field.stringValue = path;
        }
    });
}

/*
 * info: — see above.
 */
- (NSDictionary *)
info:(NSString **)problem
{
    return rule_form_info(_program.stringValue, _address.stringValue, _regex.state == NSControlStateValueOn,
                          _port.stringValue, _allow.state == NSControlStateValueOn, problem);
}

@end

/*
 * rule_editor_show — see rule_panels.h.
 */
void
rule_editor_show(NSWindow *window, Rule *rule, void (^done)(NSDictionary *info))
{
    rule_editor *editor = [[rule_editor alloc] init_with_rule:rule];
    SharedToolPanel *panel;

    shared_ui_use_ui_font(editor.view);
    panel = [SharedToolPanel panel_with_title:rule == nil ? @"Add Rule" : @"Edit Rule"
                                     headline:@"" subtitle:@"" symbol:nil content:editor.view
                                      buttons:@[ rule == nil ? @"Add" : @"Save", @"Cancel" ] destructive:-1
                                      handler:^NSString *(NSInteger index) {
        NSString *problem = nil;
        NSDictionary *info;

        if (index != 0) {
            return nil;
        }
        info = [editor info:&problem];
        if (info != nil) {
            done(info);
        }
        return problem;
    }];
    [panel show_over:window];
    [panel.window makeFirstResponder:editor.program];
}

/*
 * program_details_show — see rule_panels.h.
 */
void
program_details_show(NSWindow *window, Rule *rule, NSDictionary *program)
{
    NSDictionary *signature = program[KEY_CS_INFO];
    NSArray<NSString *> *paths = [[program[KEY_PATHS] allObjects] sortedArrayUsingSelector:@selector(compare:)];
    NSArray<NSString *> *texts = @[
        paths.count > 0 ? [paths componentsJoinedByString:@"\n"] : rule.path ?: @"Unknown",
        signature[KEY_CS_ID] ?: @"None",
        signing_text(signature),
        @([program[KEY_RULES] count]).stringValue,
    ];
    NSMutableArray<NSView *> *views = [NSMutableArray array];
    NSView *grid;

    for (NSString *text in texts) {
        NSTextField *label = shared_ui_note(text, look_form_w - look_form_label_w - look_form_gap);

        label.selectable = YES;
        label.textColor = NSColor.labelColor;
        [views addObject:label];
    }
    grid = form_grid(@[ paths.count > 1 ? @"Paths" : @"Path", @"Identifier", @"Signed by", @"Rules" ], views,
                     look_form_label_w);
    shared_ui_use_ui_font(grid);
    [[SharedToolPanel panel_with_title:@"Program Details" headline:rule_program(rule) subtitle:@"" symbol:@"app"
                               content:grid buttons:@[ @"OK" ] destructive:-1
                               handler:^NSString *(NSInteger index) { return nil; }] show_over:window];
}
