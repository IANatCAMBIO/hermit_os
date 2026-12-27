/*
 * alert_window.m — see alert_window.h.
 */
#import "alert_window.h"

#import "rule_panels.h"
#import "rule_text.h"
#import "shared_ui.h"
#import "utilities.h"

#include "look.h"

static const NSInteger custom_minutes_max     = 7 * 24 * 60;
static const NSInteger custom_minutes_default = 60;

/*
 * alert_question — a connection that waits for an answer.
 */
@interface alert_question : NSObject
@property (nonatomic, copy) NSDictionary *alert;
@property (nonatomic, copy) void (^reply)(NSDictionary *answer);
@end

@implementation alert_question
@end

/*
 * pop_up — a pop-up button of choices, each with a value.
 *
 * Inputs:
 *   titles — the choices
 *   tags   — their values
 *
 * Output:
 *   the button.
 */
static NSPopUpButton *
pop_up(NSArray<NSString *> *titles, NSArray<NSNumber *> *tags)
{
    NSPopUpButton *button = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];

    for (NSUInteger i = 0; i < titles.count; i++) {
        [button addItemWithTitle:titles[i]];
        button.lastItem.tag = tags[i].integerValue;
    }
    return button;
}

/*
 * row — views side by side on one line of text.
 *
 * Inputs:
 *   views — the views
 *
 * Output:
 *   the stack.
 */
static NSStackView *
row(NSArray<NSView *> *views)
{
    NSStackView *stack = [NSStackView stackViewWithViews:views];

    stack.alignment = NSLayoutAttributeFirstBaseline;
    stack.spacing = look_form_gap;
    return stack;
}

/*
 * warning — that an address is a known threat: a red box.
 *
 * Inputs:
 *   address — the address
 *   list    — the name of the list that has it
 *   width   — how wide to make it
 *
 * Output:
 *   the box.
 */
static NSView *
warning(NSString *address, NSString *list, CGFloat width)
{
    NSImageView *sign = shared_ui_image_view(shared_ui_symbol(@"exclamationmark.octagon.fill", look_warning_icon),
                                             look_warning_icon, look_warning_icon);
    CGFloat text_w = width - 2 * look_warning_pad - look_warning_icon - look_alert_gap;
    NSTextField *title = shared_ui_heading(@"Known malicious address");
    NSTextField *text = shared_ui_note([NSString stringWithFormat:@"%@ is on “%@”, a public list of addresses used "
                                                                   "for attacks and abuse. Block it unless you are "
                                                                   "sure of it.", address, list], text_w);
    NSStackView *parts = [NSStackView stackViewWithViews:@[
        sign, shared_ui_vstack(@[ title, text ], look_form_gap / 2)
    ]];
    NSBox *box = [[NSBox alloc] initWithFrame:NSZeroRect];

    sign.contentTintColor = title.textColor = NSColor.systemRedColor;
    text.textColor = NSColor.labelColor;
    parts.spacing = look_alert_gap;
    parts.translatesAutoresizingMaskIntoConstraints = NO;
    box.boxType = NSBoxCustom;
    box.titlePosition = NSNoTitle;
    box.borderColor = NSColor.systemRedColor;
    box.fillColor = [NSColor.systemRedColor colorWithAlphaComponent:look_warning_tint];
    box.cornerRadius = look_warning_r;
    box.contentViewMargins = NSZeroSize;
    box.translatesAutoresizingMaskIntoConstraints = NO;
    [box.contentView addSubview:parts];
    [NSLayoutConstraint activateConstraints:@[
        [parts.topAnchor constraintEqualToAnchor:box.topAnchor constant:look_warning_pad],
        [parts.leadingAnchor constraintEqualToAnchor:box.leadingAnchor constant:look_warning_pad],
        [parts.bottomAnchor constraintEqualToAnchor:box.bottomAnchor constant:-look_warning_pad],
        [box.widthAnchor constraintEqualToConstant:width],
    ]];
    return box;
}

@implementation alert_window {
    firewall *_firewall;
    threat_list *_threats;
    BOOL _warned;                                   /* the question on screen has the warning */
    NSMutableArray<alert_question *> *_questions;   /* the first is the one on screen */
    NSPopUpButton *_scope;
    NSPopUpButton *_duration;
    NSStackView *_custom;                           /* the minutes, for "For a time"  */
    NSTextField *_minutes;
    NSStepper *_minutes_step;
}

/*
 * init_with_firewall:threats: — see alert_window.h.
 */
- (instancetype)
init_with_firewall:(firewall *)firewall threats:(threat_list *)threats
{
    /* A panel that takes no key presses until it is clicked: a question that
     * comes up while the user types must not be answered by what they type,
     * nor take it from the program it was meant for.  It has no close box,
     * as the connection has to be decided. */
    NSPanel *window = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, look_alert_w, look_alert_w / 2)
                                                 styleMask:NSWindowStyleMaskTitled |
                                                           NSWindowStyleMaskNonactivatingPanel
                                                   backing:NSBackingStoreBuffered defer:YES];

    self = [super initWithWindow:window];
    if (self == nil) {
        return nil;
    }
    _firewall = firewall;
    _threats = threats;
    _questions = [NSMutableArray array];
    window.releasedWhenClosed = NO;
    window.level = NSStatusWindowLevel;
    window.hidesOnDeactivate = NO;
    window.becomesKeyOnlyIfNeeded = YES;
    window.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
                                NSWindowCollectionBehaviorFullScreenAuxiliary;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(threats_changed:)
                                               name:threat_list_changed object:threats];
    return self;
}

/*
 * threats_changed: — a new list: it may have the address of the question that
 * is on screen, as when the first one arrives just after login.
 *
 * Inputs:
 *   notification — the list's
 */
- (void)
threats_changed:(NSNotification *)notification
{
    if (!_warned && [_threats contains:_questions.firstObject.alert[KEY_HOST]]) {
        [self show_question];
    }
}

/*
 * ask:reply: — see alert_window.h.
 */
- (void)
ask:(NSDictionary *)alert reply:(void (^)(NSDictionary *))reply
{
    alert_question *question = [[alert_question alloc] init];

    question.alert = alert;
    question.reply = reply;
    [_questions addObject:question];
    if (_questions.count == 1) {
        [self show_question];
    } else {
        [self show_title];
    }
}

/*
 * drop_all — see alert_window.h.
 */
- (void)
drop_all
{
    [_questions removeAllObjects];
    [self.window orderOut:nil];
}

/*
 * show_title — the title: how many more questions wait.
 */
- (void)
show_title
{
    NSUInteger more = _questions.count - 1;

    self.window.title = more == 0 ? @"New Connection"
                                  : [NSString stringWithFormat:@"New Connection (%lu more)", (unsigned long)more];
}

/*
 * show_question — build the window around the first question, and bring it
 * up where the last one was.
 */
- (void)
show_question
{
    NSRect old = self.window.frame;
    BOOL was_shown = self.window.isVisible;
    NSView *content = [self build_content:_questions.firstObject.alert];

    self.window.contentView = content;
    [content layoutSubtreeIfNeeded];
    [self.window setContentSize:content.fittingSize];
    if (was_shown) {
        [self.window setFrameTopLeftPoint:NSMakePoint(NSMinX(old), NSMaxY(old))];
    } else {
        [self.window center];
    }
    [self show_title];
    [self.window orderFrontRegardless];
}

/*
 * build_content: — a question: the program and where it connects, a warning
 * if that is a known threat, what is known of it, what the rule is to cover, and Allow and Block.
 *
 * Inputs:
 *   alert — the engine's alert
 *
 * Output:
 *   the view.
 */
- (NSView *)
build_content:(NSDictionary *)alert
{
    NSString *path = alert[KEY_PATH] ?: @"";
    NSString *name = alert[KEY_PROCESS_NAME] ?: path.lastPathComponent;
    CGFloat inner_w = look_alert_w - 2 * look_alert_margin;
    CGFloat text_w = inner_w - look_alert_icon - look_alert_gap;
    CGFloat value_w = inner_w - look_alert_label_w - look_form_gap;
    NSImageView *icon = shared_ui_image_view(nil, look_alert_icon, look_alert_icon);
    NSTextField *title = [NSTextField wrappingLabelWithString:[name stringByAppendingString:@" wants to connect to"]];
    NSTextField *endpoint = [NSTextField wrappingLabelWithString:alert_endpoint(alert)];
    NSTextField *address = shared_ui_note(alert[KEY_HOST] ?: @"Unknown", value_w);
    NSMutableArray<NSView *> *values = [NSMutableArray arrayWithObject:address];
    NSStackView *head;
    NSStackView *buttons;
    NSStackView *column;
    NSMutableArray<NSView *> *parts;
    NSButton *allow = [NSButton buttonWithTitle:@"Allow" target:self action:@selector(allow:)];
    NSButton *block = [NSButton buttonWithTitle:@"Block" target:self action:@selector(block:)];
    NSButton *look_up = shared_ui_link(@"Look up on VirusTotal", self, @selector(look_up:));
    NSView *content = [[NSView alloc] initWithFrame:NSZeroRect];

    title.font = endpoint.font = [NSFont boldSystemFontOfSize:look_alert_name];
    title.preferredMaxLayoutWidth = endpoint.preferredMaxLayoutWidth = text_w;
    endpoint.lineBreakMode = NSLineBreakByCharWrapping;
    endpoint.toolTip = alert[KEY_URL];
    head = [NSStackView stackViewWithViews:@[ icon, shared_ui_vstack(@[ title, endpoint ], look_form_gap / 2) ]];
    head.spacing = look_alert_gap;

    for (NSString *text in @[ alert_connection(alert), path, alert_arguments(alert), alert_process(alert),
                              signing_text(alert[KEY_CS_INFO]) ]) {
        NSTextField *value = shared_ui_note(text, value_w);

        value.maximumNumberOfLines = 3;
        value.cell.truncatesLastVisibleLine = YES;
        value.toolTip = text;
        [values addObject:value];
    }
    for (NSTextField *value in values) {
        value.textColor = NSColor.labelColor;
        value.selectable = YES;
    }
    if ([alert[KEY_PROCESS_DELETED] boolValue]) {
        ((NSTextField *)values[2]).stringValue = [path stringByAppendingString:@" (deleted since it was started)"];
    }

    look_up.hidden = [_firewall flag:PREF_NO_VT_MODE] || [alert[KEY_PROCESS_DELETED] boolValue];
    look_up.toolTip = @"Opens the browser with the program’s SHA-256. The program itself is not sent.";
    buttons = [NSStackView stackViewWithViews:@[ look_up, shared_ui_spacer(), block, allow ]];
    for (NSButton *button in @[ allow, block ]) {
        [button.widthAnchor constraintGreaterThanOrEqualToConstant:shared_look_tool_btn_w].active = YES;
    }
    parts = [@[
        head,
        form_grid(@[ @"Address", @"Port", @"Program", @"Arguments", @"Process", @"Signed by" ], values,
                  look_alert_label_w),
        [self build_choices:alert],
        buttons,
    ] mutableCopy];
    _warned = [_threats contains:alert[KEY_HOST]];
    if (_warned) {
        [parts insertObject:warning(alert[KEY_HOST], _threats.name, inner_w) atIndex:1];
    }
    column = shared_ui_vstack(parts, look_alert_gap);
    [content addSubview:column];
    [NSLayoutConstraint activateConstraints:@[
        [content.widthAnchor constraintEqualToConstant:look_alert_w],
        [column.topAnchor constraintEqualToAnchor:content.topAnchor constant:look_alert_margin],
        [column.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:look_alert_margin],
        [column.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-look_alert_margin],
        [column.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-look_alert_margin],
        [buttons.widthAnchor constraintEqualToAnchor:column.widthAnchor],
    ]];
    shared_ui_use_ui_font(content);
    title.font = endpoint.font = [NSFont boldSystemFontOfSize:look_alert_name];
    [self fill_icon:icon address:address for_alert:alert];
    return content;
}

/*
 * build_choices: — what the rule covers and how long it holds, as in the
 * last answer.
 *
 * Inputs:
 *   alert — the engine's alert
 *
 * Output:
 *   the view.
 */
- (NSView *)
build_choices:(NSDictionary *)alert
{
    NSNumber *last_scope = _firewall.preferences[PREF_ALERT_LAST_RULE_SCOPE];
    NSNumber *last_duration = _firewall.preferences[PREF_ALERT_LAST_RULE_DURATION];

    _scope = pop_up(@[ @"All its connections", @"This address and port only", @"It and the programs it starts" ],
                    @[ @ACTION_SCOPE_PROCESS, @ACTION_SCOPE_ENDPOINT, @ACTION_SCOPE_PROCESS_TREE ]);
    _duration = pop_up(@[ @"Always", @"This once", @"Until the program quits", @"For a time" ],
                       @[ @(RuleDurationAlways), @(RuleDurationOnce), @(RuleDurationProcess),
                          @(RuleDurationCustom) ]);
    _duration.target = self;
    _duration.action = @selector(duration_chosen:);
    _minutes = shared_ui_number_field(self, @selector(minutes_changed:));
    _minutes_step = shared_ui_stepper(1, custom_minutes_max, 5, self, @selector(minutes_changed:));
    shared_ui_show_number(custom_minutes_default, _minutes, _minutes_step);
    _custom = row(@[ _minutes, _minutes_step, [NSTextField labelWithString:@"minutes"] ]);
    if (last_scope != nil) {
        [_scope selectItemWithTag:last_scope.integerValue];
    }
    if (last_duration != nil) {
        [_duration selectItemWithTag:last_duration.integerValue];
    }
    if ([alert[KEY_PROCESS_DELETED] boolValue]) {
        /* A rule by path would be about whatever is put there next. */
        [_duration selectItemWithTag:RuleDurationProcess];
        _duration.enabled = NO;
    }
    [self duration_chosen:_duration];
    return form_grid(@[ @"Rule for", @"Holds" ], @[ _scope, row(@[ _duration, _custom ]) ], look_alert_label_w);
}

/*
 * fill_icon:address:for_alert: — what takes time to find: the program's
 * icon, and the name of an address that came without one.
 *
 * Inputs:
 *   icon    — receives the icon
 *   address — receives the name, after the address
 *   alert   — the engine's alert
 */
- (void)
fill_icon:(NSImageView *)icon address:(NSTextField *)address for_alert:(NSDictionary *)alert
{
    NSString *path = alert[KEY_PATH] ?: @"";
    NSString *host = alert[KEY_HOST];
    BOOL has_name = alert[KEY_HOST_NAME] != nil || alert[KEY_URL] != nil;

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSImage *image = [[NSWorkspace.sharedWorkspace iconForFile:findAppBundle(path).bundlePath ?: path] copy];
        NSString *name;

        image.size = NSMakeSize(look_alert_icon, look_alert_icon);
        dispatch_async(dispatch_get_main_queue(), ^{ icon.image = image; });
        name = has_name || host == nil ? nil : resolveAddress(host).firstObject;
        if (name != nil) {
            dispatch_async(dispatch_get_main_queue(), ^{
                address.stringValue = [NSString stringWithFormat:@"%@ (%@)", host, name];
            });
        }
    });
}

/*
 * duration_chosen: — the minutes show only for a time.
 *
 * Inputs:
 *   sender — the pop-up button
 */
- (void)
duration_chosen:(NSPopUpButton *)sender
{
    _custom.hidden = sender.selectedTag != RuleDurationCustom;
}

/*
 * minutes_changed: — keep the field and its stepper on one value.
 *
 * Inputs:
 *   sender — either
 */
- (void)
minutes_changed:(NSControl *)sender
{
    shared_ui_show_number(sender.integerValue, _minutes, _minutes_step);
}

/*
 * look_up: — open VirusTotal's page on the program, by its hash.
 *
 * Inputs:
 *   sender — the link
 */
- (void)
look_up:(id)sender
{
    NSString *path = _questions.firstObject.alert[KEY_PATH];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *hash = path == nil ? nil : hashFile(path);

        dispatch_async(dispatch_get_main_queue(), ^{
            if (hash == nil) {
                shared_ui_notice(self.window, @"The program could not be read", path, nil);
                return;
            }
            [NSWorkspace.sharedWorkspace
                openURL:[NSURL URLWithString:[@"https://www.virustotal.com/gui/file/" stringByAppendingString:hash]]];
        });
    });
}

/*
 * allow:, block: — the answers.
 *
 * Inputs:
 *   sender — the button
 */
- (void)
allow:(id)sender
{
    [self answer:YES];
}

- (void)
block:(id)sender
{
    [self answer:NO];
}

/*
 * answer: — reply to the question on screen, keep the choices for the next,
 * and show that.
 *
 * Inputs:
 *   allow — whether to let the program connect
 */
- (void)
answer:(BOOL)allow
{
    alert_question *question = _questions.firstObject;
    NSInteger minutes = shared_ui_show_number(_minutes.integerValue, _minutes, _minutes_step);

    if (question == nil) {
        return;
    }
    [_questions removeObjectAtIndex:0];
    question.reply(alert_answer(question.alert, allow, _scope.selectedTag, _duration.selectedTag, minutes));
    if (_duration.enabled) {
        [_firewall change:@{ PREF_ALERT_LAST_RULE_SCOPE : @(_scope.selectedTag),
                             PREF_ALERT_LAST_RULE_DURATION : @(_duration.selectedTag) }];
    }
    if (_questions.count > 0) {
        [self show_question];
    } else {
        [self.window orderOut:nil];
    }
}

@end
