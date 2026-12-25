/*
 * watch_window.m — see watch_window.h.
 */
#import "watch_window.h"

#import "identity.h"
#import "shared_commands.h"
#import "shared_ui.h"

static const CGFloat picture_w = 640.0, picture_h = 360.0;   /* at first; also the smallest */
static const CGFloat status_bar_h = 24.0;
static const CGFloat status_inset = 10.0;
static const CGFloat banner_font_size = 40.0;
static const CGFloat banner_inset = 16.0;

static const shared_command_t commands[] = {
    { @"toggle-watch", @"Start Watching", @"r", NSEventModifierFlagCommand, SharedCommandScopeWindow,
      @"moon.stars", @"Start watching for Santa, once you have left the room" },
    { @"test-photo", @"Take a Test Photo", @"t", NSEventModifierFlagCommand, SharedCommandScopeWindow,
      @"camera", @"Take a picture now, to check the view" },
    { @"show-photos", @"Show Photos", @"o", NSEventModifierFlagCommand, SharedCommandScopeWindow,
      @"photo.on.rectangle", @"Open the folder the pictures are in" },
};

@interface watch_window () <NSWindowDelegate, NSToolbarDelegate, NSUserInterfaceValidations>
@property (nonatomic, readonly) santa_watcher *watcher;
@property (nonatomic, readonly) BOOL watching;
- (void)toggle_watch;
- (void)show_photos;
@end

void
watch_window_install_commands(void)
{
    shared_commands_install(commands, sizeof commands / sizeof commands[0]);
}

/* ── Command handlers ───────────────────────────────────────────────────── */

/*
 * run_toggle_watch — start or stop watching.
 *
 * Inputs:
 *   target — the watch_window
 *   sender — the item
 */
static void
run_toggle_watch(id target, id sender)
{
    [(watch_window *)target toggle_watch];
}

/*
 * look_toggle_watch — Start Watching, or Stop Watching while it is on.
 *
 * Inputs:
 *   target — the watch_window
 *   item   — the item being validated
 *   state  — its look, adjusted
 *
 * Output:
 *   YES once the camera runs; watching can always be stopped.
 */
static BOOL
look_toggle_watch(id target, id item, SharedCommandState *state)
{
    watch_window *window = target;

    if (window.watching) {
        shared_command_state_set(state, @"Stop Watching", @"stop.fill", NO);
    }
    return window.watching || window.watcher.session.running;
}

/*
 * run_test_photo — take a picture now.
 *
 * Inputs:
 *   target — the watch_window
 *   sender — the item
 */
static void
run_test_photo(id target, id sender)
{
    [((watch_window *)target).watcher take_test_photo];
}

/*
 * can_test_photo — a test photo needs the camera running.
 *
 * Inputs:
 *   target — the watch_window
 *   item   — the item being validated
 *   state  — its look, left alone
 *
 * Output:
 *   YES while the camera runs.
 */
static BOOL
can_test_photo(id target, id item, SharedCommandState *state)
{
    return ((watch_window *)target).watcher.session.running;
}

/*
 * run_show_photos — open the pictures' folder.
 *
 * Inputs:
 *   target — the watch_window
 *   sender — the item
 */
static void
run_show_photos(id target, id sender)
{
    [(watch_window *)target show_photos];
}

static const shared_command_handler_t handlers[] = {
    { @"toggle-watch", run_toggle_watch, look_toggle_watch },
    { @"test-photo", run_test_photo, can_test_photo },
    { @"show-photos", run_show_photos, NULL },
};
static const size_t handler_count = sizeof handlers / sizeof handlers[0];

@implementation watch_window {
    NSTextField *_status;
    NSTextField *_caught;
    NSTextField *_banner;   /* large, over the picture: readable from across the room */
    NSInteger _count;       /* pictures since launch, tests left out */
}

- (instancetype)
init_with_watcher:(santa_watcher *)watcher
{
    NSWindow *window = [[NSWindow alloc]
        initWithContentRect:NSMakeRect(0, 0, picture_w, picture_h + status_bar_h)
                  styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                            NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
                    backing:NSBackingStoreBuffered
                      defer:NO];

    self = [super initWithWindow:window];
    if (self == nil) {
        return nil;
    }
    _watcher = watcher;

    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"santa_cam"];

    toolbar.delegate = self;
    toolbar.displayMode = NSToolbarDisplayModeIconOnly;
    toolbar.allowsUserCustomization = NO;
    window.toolbarStyle = NSWindowToolbarStyleExpanded;
    window.toolbar = toolbar;
    window.title = @SANTA_CAM_APP_NAME;
    window.releasedWhenClosed = NO;
    window.delegate = self;
    [self build_content:window.contentView];
    window.contentMinSize = NSMakeSize(picture_w, picture_h + status_bar_h);
    [window center];
    window.frameAutosaveName = @"santa_cam_window";

    __weak watch_window *weak_self = self;

    watcher.on_state = ^{
        [weak_self show_state];
    };
    watcher.on_photo = ^(NSString *reason) {
        [weak_self photo_taken:reason];
    };
    watcher.on_problem = ^(NSString *problem) {
        shared_ui_status_show(weak_self.status_label, problem, NO);
        [weak_self.window.toolbar validateVisibleItems];
    };
    [self show_state];
    return self;
}

/*
 * build_content: — the camera's picture above the status bar.
 *
 * Inputs:
 *   content — the window's content view
 */
- (void)
build_content:(NSView *)content
{
    NSView *picture = [[NSView alloc] init], *bar = [[NSView alloc] init];
    AVCaptureVideoPreviewLayer *preview = [AVCaptureVideoPreviewLayer layerWithSession:_watcher.session];

    preview.videoGravity = AVLayerVideoGravityResizeAspect;
    preview.backgroundColor = NSColor.blackColor.CGColor;
    picture.layer = preview;
    picture.wantsLayer = YES;
    for (NSView *view in @[ picture, bar ]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [content addSubview:view];
        [view.leadingAnchor constraintEqualToAnchor:content.leadingAnchor].active = YES;
        [view.trailingAnchor constraintEqualToAnchor:content.trailingAnchor].active = YES;
    }
    /* A sibling of the picture, whose layer is AVFoundation's and takes no subviews. */
    _banner = [NSTextField labelWithString:@""];
    _banner.font = [NSFont monospacedDigitSystemFontOfSize:banner_font_size weight:NSFontWeightBold];
    _banner.textColor = NSColor.whiteColor;
    _banner.drawsBackground = YES;
    _banner.backgroundColor = [NSColor.blackColor colorWithAlphaComponent:0.6];
    _banner.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:_banner positioned:NSWindowAbove relativeTo:picture];
    _status = shared_ui_status_label(bar, bar.centerYAnchor, NSTextAlignmentLeft);
    _caught = shared_ui_status_label(bar, bar.centerYAnchor, NSTextAlignmentRight);
    [_caught setContentCompressionResistancePriority:NSLayoutPriorityRequired
                                      forOrientation:NSLayoutConstraintOrientationHorizontal];
    [_status setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                      forOrientation:NSLayoutConstraintOrientationHorizontal];
    [NSLayoutConstraint activateConstraints:@[
        [picture.topAnchor constraintEqualToAnchor:content.topAnchor],
        [picture.bottomAnchor constraintEqualToAnchor:bar.topAnchor],
        [_banner.topAnchor constraintEqualToAnchor:picture.topAnchor constant:banner_inset],
        [_banner.centerXAnchor constraintEqualToAnchor:picture.centerXAnchor],
        [bar.bottomAnchor constraintEqualToAnchor:content.bottomAnchor],
        [bar.heightAnchor constraintEqualToConstant:status_bar_h],
        [_status.leadingAnchor constraintEqualToAnchor:bar.leadingAnchor constant:status_inset],
        [_caught.trailingAnchor constraintEqualToAnchor:bar.trailingAnchor constant:-status_inset],
        [_status.trailingAnchor constraintLessThanOrEqualToAnchor:_caught.leadingAnchor constant:-status_inset],
    ]];
}

/*
 * status_label — the status bar's left-hand label, for the watcher's blocks.
 *
 * Output:
 *   the label.
 */
- (NSTextField *)
status_label
{
    return _status;
}

/* ── What the watcher reports ───────────────────────────────────────────── */

/*
 * show_state — say what the watcher is doing, in the status bar and the
 * banner, and bring the toolbar up to date with it.
 */
- (void)
show_state
{
    NSString *text = @"Point the camera at the tree, then choose Start Watching.";
    NSString *banner = _count == 0 ? @"" : [NSString stringWithFormat:@" 🎅 Caught! %ld %@ ", (long)_count,
                                                                      _count == 1 ? @"picture" : @"pictures"];

    switch (_watcher.state) {
    case watch_state_idle:
        break;
    case watch_state_leaving:
        text = @"Leave the room, and stay out of view until it says “Watching for Santa.”";
        banner = [NSString stringWithFormat:@" Leave the room: %ld ", (long)_watcher.seconds_left];
        break;
    case watch_state_learning:
        text = @"Learning what the empty room looks like…";
        banner = @" Stay out of view… ";
        break;
    case watch_state_watching:
        text = @"Watching for Santa.";
        break;
    }
    shared_ui_status_show(_status, text, NO);
    _banner.stringValue = banner;
    _banner.hidden = banner.length == 0;
    [self.window.toolbar validateVisibleItems];
}

/*
 * photo_taken: — count a picture, and show it large and when it was taken.
 *
 * Inputs:
 *   reason — what set it off
 */
- (void)
photo_taken:(NSString *)reason
{
    NSString *time = [NSDateFormatter localizedStringFromDate:NSDate.date dateStyle:NSDateFormatterNoStyle
                                                    timeStyle:NSDateFormatterMediumStyle];

    if ([reason isEqualToString:@"Test"]) {
        _caught.stringValue = [NSString stringWithFormat:@"Test photo saved at %@", time];
        return;
    }
    _count++;
    _caught.stringValue = [NSString stringWithFormat:@"%@ at %@ · %ld caught", reason, time, (long)_count];
    [self show_state];
}

/* ── Commands ───────────────────────────────────────────────────────────── */

/*
 * toggle_watch — start watching, or stop.
 */
- (void)
toggle_watch
{
    _watching = !_watching;
    [_watcher set_watching:_watching];
    [self.window.toolbar validateVisibleItems];
}

/*
 * show_photos — open the pictures' folder, making it if there is none yet.
 */
- (void)
show_photos
{
    NSError *error = nil;

    if (![NSFileManager.defaultManager createDirectoryAtURL:_watcher.folder withIntermediateDirectories:YES
                                                 attributes:nil error:&error]) {
        shared_ui_notice(self.window, @"Could not open the photo folder", error.localizedDescription, nil);
        return;
    }
    [NSWorkspace.sharedWorkspace openURL:_watcher.folder];
}

/*
 * run_command: — run the command of a menu or toolbar item.
 *
 * Inputs:
 *   sender — the item
 */
- (void)
run_command:(id)sender
{
    shared_command_run(handlers, handler_count, self, sender);
}

/*
 * validateUserInterfaceItem: — whether an item's command can run now.
 *
 * Inputs:
 *   item — the item, given its command's current look
 *
 * Output:
 *   YES when it can.
 */
- (BOOL)
validateUserInterfaceItem:(id<NSValidatedUserInterfaceItem>)item
{
    return shared_command_validate(handlers, handler_count, self, item, NULL);
}

/*
 * validateToolbarItem: — the same for the toolbar.
 *
 * Inputs:
 *   item — the toolbar item
 *
 * Output:
 *   YES when it can run.
 */
- (BOOL)
validateToolbarItem:(NSToolbarItem *)item
{
    return [self validateUserInterfaceItem:item];
}

/* ── The toolbar ────────────────────────────────────────────────────────── */

/*
 * toolbarDefaultItemIdentifiers: — the buttons; Show Photos at the right.
 *
 * Inputs:
 *   toolbar — the toolbar
 *
 * Output:
 *   the identifiers, the commands' own.
 */
- (NSArray<NSToolbarItemIdentifier> *)
toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar
{
    return @[ @"toggle-watch", @"test-photo", NSToolbarFlexibleSpaceItemIdentifier, @"show-photos" ];
}

/*
 * toolbarAllowedItemIdentifiers: — the same.
 *
 * Inputs:
 *   toolbar — the toolbar
 *
 * Output:
 *   the identifiers.
 */
- (NSArray<NSToolbarItemIdentifier> *)
toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar
{
    return [self toolbarDefaultItemIdentifiers:toolbar];
}

/*
 * toolbar:itemForItemIdentifier:willBeInsertedIntoToolbar: — a command's button.
 *
 * Inputs:
 *   toolbar  — the toolbar
 *   ident    — the command's identifier
 *   inserted — whether it goes in the toolbar
 *
 * Output:
 *   the item.
 */
- (NSToolbarItem *)
toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSToolbarItemIdentifier)ident
willBeInsertedIntoToolbar:(BOOL)inserted
{
    return shared_command_toolbar_item(ident);
}

@end
