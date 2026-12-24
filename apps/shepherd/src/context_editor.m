/*
 * context_editor.m — the text of the context file selected.
 */
#import "context_editor.h"

#import "context_files.h"
#import "shared_ui.h"

#include "look.h"

/* A file with changes: its text now, and when it was changed on disk as of
 * the reading they were made to. */
@interface draft : NSObject
@property (nonatomic, copy) NSString *text;
@property (nonatomic, strong) NSDate *modified;
@end

@implementation draft
@end

@interface context_editor () <NSTextViewDelegate>
@end

@implementation context_editor {
    NSView *_view;
    NSTextField *_heading;
    NSTextView *_text;
    NSDate *_modified;      /* the file's date when it was read */
    NSMutableDictionary<NSString *, draft *> *_drafts;
}

@synthesize view = _view;

/*
 * init — see context_editor.h.
 */
- (instancetype)
init
{
    self = [super init];
    if (self == nil) {
        return nil;
    }
    NSScrollView *scroll = [NSTextView scrollableTextView];
    NSBox *rule = [[NSBox alloc] initWithFrame:NSZeroRect];

    _drafts = [NSMutableDictionary dictionary];
    _view = [[NSView alloc] initWithFrame:NSZeroRect];
    _view.translatesAutoresizingMaskIntoConstraints = NO;
    _heading = [NSTextField labelWithString:@""];
    _heading.font = [NSFont systemFontOfSize:shared_look_ui_font];
    _heading.textColor = NSColor.secondaryLabelColor;
    _heading.lineBreakMode = NSLineBreakByTruncatingMiddle;
    _heading.selectable = YES;
    [_heading setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                       forOrientation:NSLayoutConstraintOrientationHorizontal];
    rule.boxType = NSBoxSeparator;
    _text = scroll.documentView;
    _text.richText = NO;
    _text.font = [NSFont monospacedSystemFontOfSize:look_editor_font weight:NSFontWeightRegular];
    _text.textContainerInset = NSMakeSize(look_editor_inset, look_editor_inset);
    _text.allowsUndo = YES;
    /* These files are read by a program: what is typed is what is meant. */
    _text.automaticQuoteSubstitutionEnabled = NO;
    _text.automaticDashSubstitutionEnabled = NO;
    _text.automaticTextReplacementEnabled = NO;
    _text.automaticSpellingCorrectionEnabled = NO;
    _text.delegate = self;
    for (NSView *part in @[ _heading, rule, scroll ]) {
        part.translatesAutoresizingMaskIntoConstraints = NO;
        [_view addSubview:part];
    }
    [NSLayoutConstraint activateConstraints:@[
        [_heading.topAnchor constraintEqualToAnchor:_view.topAnchor constant:look_editor_inset / 2],
        [_heading.leadingAnchor constraintEqualToAnchor:_view.leadingAnchor constant:look_editor_inset],
        [_heading.trailingAnchor constraintEqualToAnchor:_view.trailingAnchor constant:-look_editor_inset],
        [rule.topAnchor constraintEqualToAnchor:_heading.bottomAnchor constant:look_editor_inset / 2],
        [rule.leadingAnchor constraintEqualToAnchor:_view.leadingAnchor],
        [rule.trailingAnchor constraintEqualToAnchor:_view.trailingAnchor],
        [rule.heightAnchor constraintEqualToConstant:1],
        [scroll.topAnchor constraintEqualToAnchor:rule.bottomAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:_view.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:_view.trailingAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:_view.bottomAnchor],
    ]];
    [self show:nil];
    return self;
}

/*
 * edited — see context_editor.h.
 */
- (NSSet<NSString *> *)
edited
{
    return [NSSet setWithArray:_drafts.allKeys];
}

/*
 * set_draft: — keep or drop the changes to the file shown, and say so.
 *
 * Inputs:
 *   changes — the changes, or nil for none
 *   path    — the file
 */
- (void)
set_draft:(draft *)changes for:(NSString *)path
{
    BOOL differs = (_drafts[path] == nil) != (changes == nil);

    _drafts[path] = changes;
    if (differs && self.edited_changed != nil) {
        self.edited_changed();
    }
}

/*
 * show: — see context_editor.h.  The file is read here, on the main thread:
 * one small file, when the user picks it.
 */
- (void)
show:(NSString *)path
{
    draft *changes = path != nil ? _drafts[path] : nil;
    NSError *error = nil;
    NSString *text = nil;

    _path = [path copy];
    _modified = changes.modified;
    if (changes != nil) {
        text = changes.text;
    } else if (path != nil) {
        NSDate *modified = nil;

        text = context_file_load(path, &modified, &error);
        _modified = modified;
    }
    _heading.stringValue = path == nil ? @"Select a file to read or change it."
        : text != nil ? path.stringByAbbreviatingWithTildeInPath
                      : [NSString stringWithFormat:@"%@ cannot be shown: %@",
                                                   path.lastPathComponent, error.localizedDescription];
    _text.string = text ?: @"";
    _text.editable = text != nil;
    [_text.undoManager removeAllActionsWithTarget:_text.textStorage];
    [_text scrollRangeToVisible:NSMakeRange(0, 0)];
}

/*
 * textDidChange: — the user has typed.
 *
 * Inputs:
 *   note — the notification
 */
- (void)
textDidChange:(NSNotification *)note
{
    draft *changes = [[draft alloc] init];

    if (self.path == nil) {
        return;
    }
    changes.text = _text.string;
    changes.modified = _modified;
    [self set_draft:changes for:self.path];
}

/*
 * save: — see context_editor.h.
 */
- (void)
save:(NSWindow *)window
{
    NSString *path = self.path;
    draft *changes = path != nil ? _drafts[path] : nil;
    NSString *question = nil, *why = nil;

    if (changes == nil) {
        return;
    }
    if (![context_file_modified(path) isEqualToDate:changes.modified]) {
        question = [NSString stringWithFormat:@"Replace the newer %@?", path.lastPathComponent];
        why = @"The file has changed on disk since you opened it. Saving replaces that with what is shown here.";
    } else if ([path.pathExtension isEqualToString:@"json"] &&
               [NSJSONSerialization JSONObjectWithData:[changes.text dataUsingEncoding:NSUTF8StringEncoding]
                                               options:0 error:NULL] == nil) {
        question = [NSString stringWithFormat:@"Save %@ with a mistake in it?", path.lastPathComponent];
        why = @"It is not valid JSON, so Claude Code will not be able to read it.";
    }
    if (question == nil) {
        [self write:changes to:path window:window];
        return;
    }
    shared_ui_confirm(window, question, why, @"Save Anyway", YES, ^(BOOL confirmed) {
        if (confirmed) {
            [self write:changes to:path window:window];
        }
    });
}

/*
 * write:to:window: — write a file's changes; they stay if that fails.
 *
 * Inputs:
 *   changes — the changes
 *   path    — the file
 *   window  — the window to say so over
 */
- (void)
write:(draft *)changes to:(NSString *)path window:(NSWindow *)window
{
    NSError *error = nil;

    if (!context_file_save(path, changes.text, &error)) {
        shared_ui_notice(window, [NSString stringWithFormat:@"Could not save %@", path.lastPathComponent],
                         error.localizedDescription, nil);
        return;
    }
    if ([path isEqualToString:self.path]) {
        _modified = context_file_modified(path);
    }
    /* What was typed while the question was up is not saved yet. */
    if (_drafts[path] == changes || [_drafts[path].text isEqualToString:changes.text]) {
        [self set_draft:nil for:path];
    } else {
        _drafts[path].modified = context_file_modified(path);
    }
}

/*
 * revert — see context_editor.h.
 */
- (void)
revert
{
    if (self.path != nil) {
        [self set_draft:nil for:self.path];
        [self show:self.path];
    }
}

/*
 * forget: — see context_editor.h.
 */
- (void)
forget:(NSString *)path
{
    [self set_draft:nil for:path];
    if ([path isEqualToString:self.path]) {
        [self show:nil];
    }
}

@end
