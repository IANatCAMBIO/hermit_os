// status_menu.m — the hook in the menu bar and its menu.

#import <Cocoa/Cocoa.h>

#import "backend.h"
#import "identity.h"
#import "hotkeys.h"
#import "panel.h"
#import "prefs.h"
#import "settings_window.h"
#import "status_menu.h"
#import "switcher.h"
#import "shared_ui.h"

@class GFStatusHandler;

static NSStatusItem    *gStatusItem    = nil;
static GFStatusHandler *gStatusHandler = nil;

/*
 * gf_bundle_png — load a PNG from the bundle's Contents/Resources.
 *
 * Loaded from its file rather than with imageNamed:, which would also match
 * app_icon.icns for @"app_icon" and keeps the image cached for good. Its size
 * in points follows the file's DPI tag, as the About panel relies on.
 *
 * Inputs:
 *   name — the file's name without the .png extension
 *
 * Output:
 *   the image, or nil when the bundle has no such file (a binary run outside
 *   the .app, or a damaged bundle).
 */
static NSImage *
gf_bundle_png(NSString *name)
{
    NSString *path = [NSBundle.mainBundle pathForResource:name ofType:@"png"];
    return path ? [[NSImage alloc] initWithContentsOfFile:path] : nil;
}

@interface GFStatusHandler : NSObject
- (void)showGrid:(id)sender;
- (void)minimizeAll:(id)sender;
- (void)cascadeAll:(id)sender;
- (void)showAbout:(id)sender;
- (void)showSettings:(id)sender;
- (void)quit:(id)sender;
@end

@implementation GFStatusHandler
- (void)showGrid:(id)sender {
    if (atomic_load(&gActive)) gfOnCancel();
    // Quick switch is a hotkey-only concept — there is no modifier to release
    // when the grid is opened from the menu. Clear it so a flag left set by an
    // abandoned hotkey press (one where gf_showPanel never ran to consume it)
    // can't make this show a no-op.
    atomic_store(&gQuickSwitch, 0);
    atomic_store(&gHotkeyPressNs, 0);
    gfOnHotkey(0, 0);
}
- (void)minimizeAll:(id)sender { gf_minimizeAll(); }
- (void)cascadeAll:(id)sender  { gf_cascadeAll();  }
/*
 * showAbout: — About…: the About panel every Hermit OS app shows, with
 * maui.png in its credits. An accessory app is not activated by opening a
 * window, hence the activation, or it would appear behind the others.
 *
 * Inputs:
 *   sender — the menu item (unused)
 */
- (void)showAbout:(id)sender {
    NSTextAttachment *maui = [[NSTextAttachment alloc] init];
    maui.image = gf_bundle_png(@"maui");
    NSMutableAttributedString *picture = [[NSAttributedString attributedStringWithAttachment:maui] mutableCopy];
    NSMutableParagraphStyle *centred = [[NSMutableParagraphStyle alloc] init];
    centred.alignment = NSTextAlignmentCenter;
    [picture addAttribute:NSParagraphStyleAttributeName value:centred range:NSMakeRange(0, picture.length)];
    [NSApp activateIgnoringOtherApps:YES];
    shared_ui_show_about(nil, maui.image ? picture : nil);
}
- (void)showSettings:(id)sender {
    [gSettingsController showSettings:nil];
}
- (void)quit:(id)sender {
    [NSApp terminate:nil];
}
@end

// Build a template menu-bar image from an image of any size.
//
// Two source shapes are supported:
//   * Transparent-background images (e.g. PNG with an alpha channel) —
//     used directly; alpha already encodes the silhouette.
//   * Opaque-background images (e.g. JPEG, black-on-white) — we convert
//     luminance into alpha so the bright background becomes transparent
//     and the dark strokes stay opaque.
//
// Template images pick up the menu bar's foreground color automatically
// in light/dark mode + on hover/highlight.
static NSImage *gf_makeMenuIcon(NSImage *raw) {
    if (!raw) return nil;
    CGImageRef src = [raw CGImageForProposedRect:NULL context:nil hints:nil];
    if (!src) return raw;

    CGImageAlphaInfo info = CGImageGetAlphaInfo(src);
    BOOL srcHasAlpha = !(info == kCGImageAlphaNone        ||
                         info == kCGImageAlphaNoneSkipFirst ||
                         info == kCGImageAlphaNoneSkipLast);

    // Render into an RGBA bitmap at a size that comfortably exceeds the
    // menu bar's height.
    size_t sw = CGImageGetWidth(src), sh = CGImageGetHeight(src);
    const size_t maxDim = 64;
    CGFloat scale = MIN((CGFloat)maxDim / sw, (CGFloat)maxDim / sh);
    if (scale > 1) scale = 1;
    size_t dw = MAX((size_t)1, (size_t)(sw * scale));
    size_t dh = MAX((size_t)1, (size_t)(sh * scale));

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, dw, dh, 8, dw*4, cs,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!ctx) return raw;

    CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
    CGContextDrawImage(ctx, CGRectMake(0, 0, dw, dh), src);

    if (!srcHasAlpha) {
        // Opaque source: derive alpha from luminance, force RGB → black.
        uint8_t *px = (uint8_t *)CGBitmapContextGetData(ctx);
        size_t stride = CGBitmapContextGetBytesPerRow(ctx);
        for (size_t y = 0; y < dh; y++) {
            uint8_t *row = px + y*stride;
            for (size_t x = 0; x < dw; x++) {
                uint8_t *p = row + x*4;
                uint16_t luma = (uint16_t)p[0] + p[1] + p[2];
                uint8_t  a    = (uint8_t)(255 - (luma / 3));
                p[0] = 0; p[1] = 0; p[2] = 0; p[3] = a;
            }
        }
    }

    CGImageRef out = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    NSImage *icon = [[NSImage alloc] initWithCGImage:out size:NSMakeSize(18, 18)];
    CGImageRelease(out);
    icon.template = YES;
    return icon;
}

void installStatusItem(void) {
    NSImage *icon = gf_makeMenuIcon(gf_bundle_png(@"app_icon"));
    gStatusHandler = [GFStatusHandler new];
    gStatusItem = [[NSStatusBar systemStatusBar]
        statusItemWithLength:NSVariableStatusItemLength];
    gStatusItem.button.image   = icon;
    gStatusItem.button.toolTip = @GO_FISH_APP_NAME;

    gf_loadPrefs();

    NSMenu *menu = [[NSMenu alloc] init];
    NSMenuItem *showItem = [[NSMenuItem alloc] initWithTitle:@"Show Window Grid"
                                                      action:@selector(showGrid:)
                                               keyEquivalent:@""];
    showItem.target = gStatusHandler;
    [menu addItem:showItem];

    [menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *minItem = [[NSMenuItem alloc] initWithTitle:@"Minimize All"
                                                     action:@selector(minimizeAll:)
                                              keyEquivalent:@""];
    minItem.target = gStatusHandler;
    [menu addItem:minItem];

    NSMenuItem *cascadeItem = [[NSMenuItem alloc] initWithTitle:@"Cascade All"
                                                         action:@selector(cascadeAll:)
                                                  keyEquivalent:@""];
    cascadeItem.target = gStatusHandler;
    [menu addItem:cascadeItem];

    [menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *aboutItem = [[NSMenuItem alloc] initWithTitle:@"About…"
                                                       action:@selector(showAbout:)
                                                keyEquivalent:@""];
    aboutItem.target = gStatusHandler;
    [menu addItem:aboutItem];

    gSettingsController = [GFSettingsWindowController new];
    NSMenuItem *settingsItem = [[NSMenuItem alloc] initWithTitle:@"Settings…"
                                                          action:@selector(showSettings:)
                                                   keyEquivalent:@","];
    settingsItem.target = gStatusHandler;
    [menu addItem:settingsItem];

    [menu addItem:[NSMenuItem separatorItem]];

    NSMenuItem *quitItem = [[NSMenuItem alloc] initWithTitle:@"Quit"
                                                      action:@selector(quit:)
                                               keyEquivalent:@"q"];
    quitItem.target = gStatusHandler;
    [menu addItem:quitItem];
    gStatusItem.menu = menu; // clicking the icon now pops this menu
}
