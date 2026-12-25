/*
 * ui_check.m — the window, built in-process without a camera, with light
 * and dark snapshots.
 *
 * Usage: ui_check <snapshot folder>
 */
#import "identity.h"
#import "test_check.h"
#import "watch_window.h"

/*
 * snapshot — draw the window, frame and all, to a PNG.
 *
 * Inputs:
 *   window — the window
 *   path   — the file
 *
 * Output:
 *   whether it was written.
 */
static BOOL
snapshot(NSWindow *window, NSString *path)
{
    NSView *frame = window.contentView.superview;
    NSBitmapImageRep *bitmap = [frame bitmapImageRepForCachingDisplayInRect:frame.bounds];

    [frame cacheDisplayInRect:frame.bounds toBitmapImageRep:bitmap];
    return [[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES];
}

/*
 * main — run the checks.
 *
 * Output:
 *   0 when all passed, 1 otherwise.
 */
int
main(int argc, char **argv)
{
    @autoreleasepool {
        if (argc != 2) {
            fprintf(stderr, "usage: ui_check <snapshot folder>\n");
            return 1;
        }
        [NSApplication sharedApplication];
        watch_window_install_commands();

        __weak watch_window *released = nil;

        @autoreleasepool {
            santa_watcher *watcher = [[santa_watcher alloc] init_with_folder:[NSURL fileURLWithPath:@(argv[1])]];
            watch_window *controller = [[watch_window alloc] init_with_watcher:watcher];
            NSWindow *window = controller.window;

            released = controller;
            check_str(window.title, @SANTA_CAM_APP_NAME, @"the title bar names the app");
            check((window.styleMask & NSWindowStyleMaskTitled) != 0 &&
                  (window.styleMask & NSWindowStyleMaskFullSizeContentView) == 0 &&
                  !window.titlebarAppearsTransparent, @"it is a real title bar");
            check(window.toolbarStyle == NSWindowToolbarStyleExpanded && window.toolbar.items.count == 4,
                  @"the toolbar is below it, with its buttons");
            watcher.on_photo(@"Person");
            for (NSAppearanceName name in @[ NSAppearanceNameAqua, NSAppearanceNameDarkAqua ]) {
                NSString *file = [NSString stringWithFormat:@"%s/%@.png", argv[1], name];

                window.appearance = [NSAppearance appearanceNamed:name];
                [window layoutIfNeeded];
                check_spin(0.2);
                check(snapshot(window, file), [@"snapshot " stringByAppendingString:name]);
            }
            [window close];
        }
        check_spin(0.2);
        check(released == nil, @"a closed window is released");
    }
    return check_result();
}
