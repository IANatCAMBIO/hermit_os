#import "preview_window.h"

#import <WebKit/WebKit.h>

#import "font_pref.h"

static NSString *const toolbar_open_id = @"open";
static NSString *const toolbar_reload_id = @"reload";

@interface markdown_preview_window () <NSToolbarDelegate, NSWindowDelegate,
                                       WKNavigationDelegate, NSMenuItemValidation>
@property (nonatomic, readwrite) NSURL *file_url;
@property (nonatomic) WKWebView *web_view;
@property (nonatomic) NSURL *viewer_url;
@property (nonatomic) NSDate *rendered_date;
@property (nonatomic) BOOL page_ready;
@property (nonatomic) id font_observer;
@end

/*
 * is_markdown_url — whether a file URL names a markdown document, judged by
 * extension.
 *
 * Inputs:
 *   url — any URL
 *
 * Output:
 *   YES for a file URL ending in .md, .markdown, .mdown or .mkd.
 */
static BOOL
is_markdown_url(NSURL *url)
{
    if (!url.isFileURL) {
        return NO;
    }
    NSString *ext = url.pathExtension.lowercaseString;
    return [@[@"md", @"markdown", @"mdown", @"mkd"] containsObject:ext];
}

/*
 * modification_date — when a file was last modified.
 *
 * Inputs:
 *   url — file URL
 *
 * Output:
 *   The modification date, or nil if the file cannot be read.
 */
static NSDate *
modification_date(NSURL *url)
{
    NSDate *date = nil;
    [url getResourceValue:&date forKey:NSURLContentModificationDateKey error:NULL];
    return date;
}

@implementation markdown_preview_window

/*
 * init_with_file_url: — see preview_window.h.
 */
- (instancetype)
init_with_file_url:(NSURL *)url
{
    NSWindow *window = [[NSWindow alloc]
        initWithContentRect:NSMakeRect(0, 0, 900, 720)
                  styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                            NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
                    backing:NSBackingStoreBuffered
                      defer:NO];
    window.releasedWhenClosed = NO;
    self = [super initWithWindow:window];
    if (self == nil) {
        return nil;
    }

    window.delegate = self;
    window.toolbarStyle = NSWindowToolbarStyleExpanded;
    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"markdown_preview_toolbar"];
    toolbar.delegate = self;
    toolbar.displayMode = NSToolbarDisplayModeIconOnly;
    toolbar.allowsUserCustomization = NO;
    window.toolbar = toolbar;

    self.web_view = [[WKWebView alloc] initWithFrame:NSZeroRect
                                       configuration:[[WKWebViewConfiguration alloc] init]];
    self.web_view.navigationDelegate = self;
    self.web_view.allowsMagnification = YES;
    window.contentView = self.web_view;

    __weak markdown_preview_window *weak_self = self;
    self.font_observer = [NSNotificationCenter.defaultCenter
        addObserverForName:font_pref_did_change_notification
                    object:nil
                     queue:NSOperationQueue.mainQueue
                usingBlock:^(NSNotification *note) {
        (void)note;
        [weak_self apply_font];
    }];

    /* Read access to everything, because a document's images can be anywhere;
     * the page runs no script but the app's own (viewer.html). */
    self.viewer_url = [[NSBundle mainBundle] URLForResource:@"viewer" withExtension:@"html"];
    [self.web_view loadFileURL:self.viewer_url allowingReadAccessToURL:[NSURL fileURLWithPath:@"/"]];

    [self show_file:url];
    [window center];
    return self;
}

/*
 * show_file: — switch to a file: update the title bar and draw it once the
 * page has loaded.
 *
 * Inputs:
 *   url — file URL of the markdown file
 */
- (void)
show_file:(NSURL *)url
{
    self.file_url = url;
    self.window.title = url.lastPathComponent;
    self.window.representedURL = url;
    if (self.page_ready) {
        [self render];
    }
}

/*
 * render — read the file and hand it to the page's render() function. A file
 * that cannot be read is shown as a message instead of leaving the old text.
 */
- (void)
render
{
    NSError *error = nil;
    NSString *text = [NSString stringWithContentsOfURL:self.file_url
                                              encoding:NSUTF8StringEncoding
                                                 error:&error];
    if (text == nil) {
        text = [NSString stringWithFormat:@"**Cannot read** `%@`\n\n%@",
                self.file_url.lastPathComponent, error.localizedDescription];
    }
    self.rendered_date = modification_date(self.file_url);

    NSString *base = [self.file_url URLByDeletingLastPathComponent].absoluteString;
    NSData *json = [NSJSONSerialization dataWithJSONObject:@[text, base] options:0 error:NULL];
    NSString *args = [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding];
    NSString *js = [NSString stringWithFormat:@"%@; render(...%@)", font_pref_script(), args];
    [self.web_view evaluateJavaScript:js completionHandler:nil];
}

/*
 * refresh_if_modified — see preview_window.h.
 */
- (void)
refresh_if_modified
{
    NSDate *date = modification_date(self.file_url);
    if (self.page_ready && ![date isEqual:self.rendered_date]) {
        [self render];
    }
}

/*
 * reload: — toolbar and menu action: redraw the file unconditionally.
 *
 * Inputs:
 *   sender — the control that sent the action
 */
- (void)
reload:(id)sender
{
    if (self.page_ready) {
        [self render];
    }
}

/*
 * apply_font — restyle the shown page to the stored font. Only the CSS
 * variables change, so this is a repaint: the markdown is not parsed again.
 */
- (void)
apply_font
{
    if (self.page_ready) {
        [self.web_view evaluateJavaScript:font_pref_script() completionHandler:nil];
    }
}

/*
 * show_fonts: — View > Font…: open the system font panel on the font the
 * page is drawing with. The size comes from the page rather than from a
 * constant here, so the stylesheet stays the one definition of the default;
 * reading it needs the page, hence the completion handler. The family is
 * taken at its regular face, because only family and size are applied.
 *
 * The panel's own changeFont: does not come back to this controller: the
 * WKWebView is first responder and implements changeFont: itself, so it
 * would swallow it. The app delegate is the font manager's target instead.
 *
 * Inputs:
 *   sender — the menu item that sent the action
 */
- (void)
show_fonts:(id)sender
{
    (void)sender;
    [self.web_view evaluateJavaScript:@"parseFloat(getComputedStyle(document.body).fontSize)"
                   completionHandler:^(id value, NSError *error) {
        (void)error;
        double size = [value doubleValue];
        if (size <= 0) {
            size = NSFont.systemFontSize;
        }

        NSFontManager *manager = NSFontManager.sharedFontManager;
        NSString *family = font_pref_family();
        NSFont *font = nil;
        if (family != nil) {
            /* weight 5, no traits: the family's regular face. */
            font = [manager fontWithFamily:family traits:0 weight:5 size:size];
        }
        if (font == nil) {
            font = [NSFont systemFontOfSize:size];
        }
        [manager setSelectedFont:font isMultiple:NO];
        [manager orderFrontFontPanel:nil];
    }];
}

/*
 * reset_font: — View > Use Default Font: go back to the stylesheet's font.
 *
 * Inputs:
 *   sender — the menu item that sent the action
 */
- (void)
reset_font:(id)sender
{
    (void)sender;
    font_pref_reset();
}

/*
 * validateMenuItem: — greys out Use Default Font while the default is
 * already in use. Everything else routed here stays enabled.
 *
 * Inputs:
 *   item — the menu item being validated
 *
 * Output:
 *   YES to enable the item.
 */
- (BOOL)
validateMenuItem:(NSMenuItem *)item
{
    if (item.action == @selector(reset_font:)) {
        return font_pref_family() != nil;
    }
    return YES;
}

/*
 * webView:didFinishNavigation: — the viewer page has loaded; draw the file.
 */
- (void)
webView:(WKWebView *)web_view didFinishNavigation:(WKNavigation *)navigation
{
    self.page_ready = YES;
    [self render];
}

/*
 * webView:decidePolicyForNavigationAction:decisionHandler: — keep the window
 * on the viewer page: nothing else is ever loaded in it. A clicked link to a
 * markdown file replaces the shown file, a web or mail address opens in its
 * app, any other file is shown in Finder rather than opened (it could be a
 * program), and other schemes are ignored.
 */
- (void)
webView:(WKWebView *)web_view
decidePolicyForNavigationAction:(WKNavigationAction *)action
decisionHandler:(void (^)(WKNavigationActionPolicy))handler
{
    if (action.navigationType != WKNavigationTypeLinkActivated) {
        BOOL is_viewer = [action.request.URL isEqual:self.viewer_url];
        handler(is_viewer ? WKNavigationActionPolicyAllow : WKNavigationActionPolicyCancel);
        return;
    }
    handler(WKNavigationActionPolicyCancel);

    NSURL *url = action.request.URL;
    if (is_markdown_url(url)) {
        NSURLComponents *parts = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
        parts.fragment = nil;
        [self show_file:parts.URL];
    } else if (url.isFileURL) {
        [[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:@[url]];
    } else if ([@[@"http", @"https", @"mailto"] containsObject:url.scheme.lowercaseString]) {
        [[NSWorkspace sharedWorkspace] openURL:url];
    }
}

/*
 * toolbarAllowedItemIdentifiers: — Open and Reload.
 */
- (NSArray<NSToolbarItemIdentifier> *)
toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar
{
    return @[toolbar_open_id, toolbar_reload_id];
}

/*
 * toolbarDefaultItemIdentifiers: — Open and Reload, in that order.
 */
- (NSArray<NSToolbarItemIdentifier> *)
toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar
{
    return @[toolbar_open_id, toolbar_reload_id];
}

/*
 * toolbar:itemForItemIdentifier:willBeInsertedIntoToolbar: — build a bordered
 * SF Symbol button. Actions have no target, so they travel the responder
 * chain: reload: reaches this controller, open_document: the app delegate.
 */
- (NSToolbarItem *)
toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSToolbarItemIdentifier)identifier
willBeInsertedIntoToolbar:(BOOL)flag
{
    BOOL is_open = [identifier isEqualToString:toolbar_open_id];
    NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
    item.label = is_open ? @"Open" : @"Reload";
    item.toolTip = is_open ? @"Open a markdown file (⌘O)" : @"Reload the file (⌘R)";
    item.image = [NSImage imageWithSystemSymbolName:(is_open ? @"folder" : @"arrow.clockwise")
                           accessibilityDescription:item.label];
    item.bordered = YES;
    item.action = is_open ? @selector(open_document:) : @selector(reload:);
    return item;
}

/*
 * windowWillClose: — tell the owner to drop this controller.
 */
- (void)
windowWillClose:(NSNotification *)notification
{
    self.web_view.navigationDelegate = nil;
    [NSNotificationCenter.defaultCenter removeObserver:self.font_observer];
    if (self.on_close != nil) {
        self.on_close(self);
    }
}

@end
