#import <Cocoa/Cocoa.h>

/*
 * markdown_preview_window — one read-only preview window: a titled window with
 * a toolbar (Open, Reload) around a WKWebView that renders the file with
 * marked and mermaid, both bundled in the app.
 */
@interface markdown_preview_window : NSWindowController

/* The file being shown. Changes when the user follows a link to another .md. */
@property (nonatomic, readonly) NSURL *file_url;

/* Called once, when the window closes, so the owner can release it. */
@property (nonatomic, copy) void (^on_close)(markdown_preview_window *window);

/*
 * init_with_file_url: — create a window and start showing a markdown file.
 *
 * Inputs:
 *   url — file URL of the markdown file; must not be nil
 *
 * Output:
 *   The window controller. An unreadable file is shown as an error message
 *   in the page, not as a failure here.
 */
- (instancetype)init_with_file_url:(NSURL *)url;

/*
 * refresh_if_modified — re-render only if the file changed on disk since it
 * was last drawn, so callers can poll cheaply (e.g. on app activation).
 */
- (void)refresh_if_modified;

@end
