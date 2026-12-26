/*
 * activity_window.m — what the mounts cost the Mac, and the log.
 */
#import "activity_window.h"

#import "graph_view.h"
#import "provider_log.h"
#import "shared_ui.h"

#include "identity.h"
#include "look.h"
#include "process_usage.h"

/* The programs watched, in the order of the graphs' lines. */
static const char *const program_names[] = { DRIVES_EXTENSION_NAME, "fileproviderd" };
static const shared_color_t program_colours[] = { look_series_1, look_series_2 };
enum { program_count = 2, processes_max = 16 };

static const NSInteger log_minutes = 30;
static const NSUInteger log_lines_max = 2000;

@interface activity_window () <NSWindowDelegate>
@end

@implementation activity_window {
    graph_view *_processor;
    graph_view *_memory;
    NSTextView *_log;
    NSTextField *_log_note;
    NSButton *_errors_only;
    NSArray<NSString *> *_lines;                    /* the log as last read      */
    NSTimer *_timer;                                /* nil while closed          */
    NSDictionary<NSNumber *, NSNumber *> *_before;  /* processor ns used, by pid */
    NSDate *_sampled;
}

/*
 * shared — see activity_window.h.
 */
+ (instancetype)
shared
{
    static activity_window *window;

    if (window == nil) {
        window = [[activity_window alloc] init];
    }
    return window;
}

/*
 * init — the window, not yet shown.
 *
 * Output: the controller.
 */
- (instancetype)
init
{
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, look_activity_w, look_activity_h)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                             NSWindowStyleMaskMiniaturizable |
                                                             NSWindowStyleMaskResizable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];

    self = [super initWithWindow:window];
    if (self == nil) {
        return nil;
    }
    window.title = @"Activity";
    window.contentMinSize = NSMakeSize(look_activity_min_w, look_activity_min_h);
    window.releasedWhenClosed = NO;
    window.tabbingMode = NSWindowTabbingModeDisallowed;
    window.delegate = self;
    [self build_content];
    [window center];
    window.frameAutosaveName = @"activity";
    return self;
}

/*
 * build_content — the two graphs over the log.
 */
- (void)
build_content
{
    NSView *root = self.window.contentView;
    NSArray<NSString *> *names = @[ @"Drives", @"macOS File Provider" ];
    NSScrollView *scroll = [NSTextView scrollableTextView];
    NSButton *reload = [NSButton buttonWithTitle:@"Read Again" target:self action:@selector(read_log)];
    NSStackView *bar, *column;

    _processor = [[graph_view alloc] init_with_title:@"Processor" names:names colours:program_colours
                                              format:^NSString *(double value) {
        return [NSString stringWithFormat:value < 10 && value > 0 ? @"%.1f%%" : @"%.0f%%", value];
    }];
    _processor.toolTip = @"100% is one processor core";
    _memory = [[graph_view alloc] init_with_title:@"Memory" names:names colours:program_colours
                                           format:^NSString *(double value) {
        return [NSString stringWithFormat:@"%.0f MB", value];
    }];

    _log = scroll.documentView;
    _log.editable = NO;
    _log.textContainerInset = NSMakeSize(4, 4);
    scroll.borderType = NSBezelBorder;
    _log_note = shared_ui_note(@"", 0);
    _log_note.preferredMaxLayoutWidth = 0;
    _errors_only = [NSButton checkboxWithTitle:@"Errors only" target:self action:@selector(show_log)];
    bar = [NSStackView stackViewWithViews:@[ shared_ui_heading(@"File Provider Log"), _log_note, shared_ui_spacer(),
                                             _errors_only, reload ]];
    column = shared_ui_vstack(@[ _processor, _memory, bar, scroll ], look_activity_inset);
    [root addSubview:column];
    for (NSView *view in column.arrangedSubviews) {
        [view.widthAnchor constraintEqualToAnchor:column.widthAnchor].active = YES;
    }
    [NSLayoutConstraint activateConstraints:@[
        [column.topAnchor constraintEqualToAnchor:root.topAnchor constant:look_activity_inset],
        [column.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:look_activity_inset],
        [column.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-look_activity_inset],
        [column.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-look_activity_inset],
        [scroll.heightAnchor constraintGreaterThanOrEqualToConstant:look_log_min_h],
    ]];
    shared_ui_use_ui_font(bar);
}

/*
 * showWindow: — show it, and start sampling and read the log.
 *
 * Inputs:
 *   sender — the item chosen
 */
- (void)
showWindow:(id)sender
{
    __weak activity_window *weak_self = self;

    [super showWindow:sender];
    if (_timer != nil) {
        return;
    }
    _timer = [NSTimer timerWithTimeInterval:look_sample_s repeats:YES block:^(NSTimer *timer) {
        [weak_self sample];
    }];
    [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
    [self sample];
    [self read_log];
}

/*
 * windowWillClose: — stop sampling.
 *
 * Inputs:
 *   note — the notification
 */
- (void)
windowWillClose:(NSNotification *)note
{
    [_timer invalidate];
    _timer = nil;
    _before = nil;
}

/* ── The graphs ─────────────────────────────────────────────────────────── */

/*
 * sample — add what each program has used since the last sample.  The first
 * gives only something to compare with.
 */
- (void)
sample
{
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        process_usage_t *usages = calloc(processes_max, sizeof(*usages));
        size_t count = usages != NULL ? process_usage_read(program_names, program_count, usages, processes_max) : 0;
        NSData *found = [NSData dataWithBytesNoCopy:usages length:count * sizeof(*usages) freeWhenDone:YES];

        dispatch_async(dispatch_get_main_queue(), ^{
            [self add_sample:found];
        });
    });
}

/*
 * add_sample: — put a sample in the graphs.
 *
 * Inputs:
 *   found — the process_usage_t of each process
 */
- (void)
add_sample:(NSData *)found
{
    const process_usage_t *usages = found.bytes;
    size_t count = found.length / sizeof(*usages);
    NSMutableDictionary<NSNumber *, NSNumber *> *used = [NSMutableDictionary dictionary];
    NSDate *now = [NSDate date];
    double passed = [now timeIntervalSinceDate:_sampled ?: now];
    double percent[program_count] = { 0 }, megabytes[program_count] = { 0 };

    for (size_t i = 0; i < count; i++) {
        size_t line = strcmp(usages[i].name, program_names[0]) == 0 ? 0 : 1;
        NSNumber *before = _before[@(usages[i].pid)];

        used[@(usages[i].pid)] = @(usages[i].cpu_ns);
        megabytes[line] += (double)usages[i].memory / (1 << 20);
        if (before != nil && passed > 0 && usages[i].cpu_ns >= before.unsignedLongLongValue) {
            percent[line] += (double)(usages[i].cpu_ns - before.unsignedLongLongValue) / 1e9 / passed * 100;
        }
    }
    if (_before != nil) {
        [_processor add:@[ @(percent[0]), @(percent[1]) ]];
        [_memory add:@[ @(megabytes[0]), @(megabytes[1]) ]];
    }
    _before = used;
    _sampled = now;
}

/* ── The log ────────────────────────────────────────────────────────────── */

/*
 * read_log — read the log again.
 */
- (void)
read_log
{
    _log_note.stringValue = @"Reading…";
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSArray<NSString *> *lines = provider_log_read(log_minutes);

        dispatch_async(dispatch_get_main_queue(), ^{
            self->_lines = lines;
            [self show_log];
        });
    });
}

/*
 * show_log — show the log's latest lines, errors in bold, or only those.
 */
- (void)
show_log
{
    NSFont *plain = [NSFont monospacedSystemFontOfSize:look_log_font weight:NSFontWeightRegular];
    NSFont *bold = [NSFont monospacedSystemFontOfSize:look_log_font weight:NSFontWeightBold];
    NSMutableAttributedString *text = [[NSMutableAttributedString alloc] init];
    NSMutableArray<NSString *> *wanted = [NSMutableArray array];
    BOOL errors_only = _errors_only.state == NSControlStateValueOn;

    for (NSString *line in _lines) {
        if (!errors_only || provider_log_kind(line) != log_line_plain) {
            [wanted addObject:line];
        }
    }
    if (_lines == nil) {
        _log_note.stringValue = @"The system log could not be read.";
    } else if (wanted.count == 0) {
        _log_note.stringValue = errors_only ? @"No errors in the last half hour" : @"Nothing in the last half hour";
    } else {
        _log_note.stringValue = wanted.count > log_lines_max ? @"The latest of the last half hour"
                                                             : @"The last half hour";
    }
    if (wanted.count > log_lines_max) {
        [wanted removeObjectsInRange:NSMakeRange(0, wanted.count - log_lines_max)];
    }
    for (NSString *line in wanted) {
        BOOL error = errors_only || provider_log_kind(line) != log_line_plain;

        [text appendAttributedString:[[NSAttributedString alloc]
                                         initWithString:[line stringByAppendingString:@"\n"]
                                             attributes:@{ NSFontAttributeName : error ? bold : plain,
                                                           NSForegroundColorAttributeName : NSColor.labelColor }]];
    }
    [_log.textStorage setAttributedString:text];
    [_log scrollToEndOfDocument:nil];
}

@end
