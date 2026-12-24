#import "grid_view.h"
#import <QuickLookThumbnailing/QuickLookThumbnailing.h>

const CGFloat files_grid_picture_size = 128.0;

static const CGFloat card_pad      = 8.0;    /* around the picture and the name */
static const CGFloat card_name_h   = 32.0;   /* two lines of the name */
static const CGFloat card_gap      = 8.0;    /* between cards and at the edges */
static const CGFloat card_radius   = 6.0;
static const CGFloat selected_fill = 0.3;    /* accent colour behind a selected card */

/* Memory the thumbnails already made may take: about 500 at 2x. */
static const NSUInteger thumbnail_cache_bytes = 128 * 1024 * 1024;

static NSString * const card_ident = @"files.card";

/*
 * thumbnail_cache — the thumbnails made so far, shared by every grid, so
 * that a folder re-listed or scrolled back to shows them at once.
 *
 * Output: the cache, keyed by thumbnail_key.
 */
static NSCache<NSString *, NSImage *> *
thumbnail_cache(void)
{
    static NSCache<NSString *, NSImage *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [[NSCache alloc] init];
        cache.totalCostLimit = thumbnail_cache_bytes;
    });
    return cache;
}

/*
 * thumbnail_key — what a thumbnail is kept under. The modification date and
 * size are part of it, so an image edited in place gets a new one.
 *
 * Inputs:
 *   item  — the image file
 *   scale — pixels per point it is made for
 *
 * Output: the key.
 */
static NSString *
thumbnail_key(files_item *item, CGFloat scale)
{
    return [NSString stringWithFormat:@"%g:%.6f:%lld:%@", scale,
            item.modified.timeIntervalSinceReferenceDate, item.size, item.path];
}

/* ── A card ──────────────────────────────────────────────────────────── */

/*
 * files_card_view — a card's background: the accent colour, lightly, when
 * the card is marked.
 */
@interface files_card_view : NSView
@property (nonatomic, assign) BOOL marked;
@end

@implementation files_card_view

/*
 * setMarked: — marks the card, or stops marking it.
 *
 * Inputs:
 *   marked — YES while selected, or under a drop that would go into it
 */
- (void)
setMarked:(BOOL)marked
{
    if (_marked == marked) return;
    _marked = marked;
    self.needsDisplay = YES;
}

/*
 * drawRect: — the background of a marked card. The accent colour is thinned
 * rather than solid so that the name keeps its colour, which an inline
 * rename then shows on a text field's background.
 *
 * Inputs:
 *   dirty — area to draw (unused)
 */
- (void)
drawRect:(NSRect)dirty
{
    if (!self.marked) return;
    [[NSColor.controlAccentColor colorWithAlphaComponent:selected_fill] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:card_radius yRadius:card_radius] fill];
}

@end

/*
 * files_card — the grid item of one file or folder.
 */
@interface files_card : NSCollectionViewItem
@property (nonatomic, strong) QLThumbnailGenerationRequest *request;   /* under way; nil if none */
@property (nonatomic, assign) BOOL                          is_folder; /* a drop can go into it */
@end

@implementation files_card

/*
 * loadView — the picture, and under it the name on up to two lines.
 */
- (void)
loadView
{
    CGFloat size = files_grid_picture_size;
    files_card_view *card = [[files_card_view alloc]
        initWithFrame:NSMakeRect(0, 0, size + 2 * card_pad, size + card_name_h + 2 * card_pad)];
    NSImageView *picture  = shared_ui_image_view(nil, size, size);
    NSTextField *name     = [NSTextField wrappingLabelWithString:@""];
    name.selectable           = NO;      /* a click on the name selects the card */
    name.font                 = [NSFont systemFontOfSize:12.0];
    name.alignment            = NSTextAlignmentCenter;
    name.maximumNumberOfLines = 2;
    name.focusRingType        = NSFocusRingTypeNone;
    name.cell.lineBreakMode   = NSLineBreakByCharWrapping;   /* file names have few spaces */
    name.cell.truncatesLastVisibleLine = YES;
    name.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:picture];
    [card addSubview:name];
    [NSLayoutConstraint activateConstraints:@[
        [picture.topAnchor     constraintEqualToAnchor:card.topAnchor constant:card_pad],
        [picture.centerXAnchor constraintEqualToAnchor:card.centerXAnchor],
        [name.topAnchor        constraintEqualToAnchor:picture.bottomAnchor constant:card_pad / 2],
        [name.centerXAnchor    constraintEqualToAnchor:card.centerXAnchor],
        [name.widthAnchor      constraintEqualToConstant:size],
        [name.heightAnchor     constraintLessThanOrEqualToConstant:card_name_h],
    ]];
    self.view      = card;
    self.imageView = picture;
    self.textField = name;
}

/*
 * update_mark — marks the card while it is selected, while a drag of the
 * selection rectangle is about to select it, and while a drop would go into
 * it; a drop over a file goes to the folder shown, so a file is not marked.
 */
- (void)
update_mark
{
    NSCollectionViewItemHighlightState state = self.highlightState;
    BOOL marked = self.selected && state != NSCollectionViewItemHighlightForDeselection;
    if (state == NSCollectionViewItemHighlightForSelection) marked = YES;
    if (state == NSCollectionViewItemHighlightAsDropTarget && self.is_folder) marked = YES;
    ((files_card_view *)self.view).marked = marked;
}

/*
 * setSelected: — the card follows its selection.
 *
 * Inputs:
 *   selected — YES when selected
 */
- (void)
setSelected:(BOOL)selected
{
    [super setSelected:selected];
    [self update_mark];
}

/*
 * setHighlightState: — the card follows a selection rectangle or drop.
 *
 * Inputs:
 *   state — the new state
 */
- (void)
setHighlightState:(NSCollectionViewItemHighlightState)state
{
    [super setHighlightState:state];
    [self update_mark];
}

/*
 * cancel_request — stops the thumbnail being made, if any. An answer that
 * still arrives is dropped (request_thumbnail:key:scale:).
 */
- (void)
cancel_request
{
    if (!self.request) return;
    [QLThumbnailGenerator.sharedGenerator cancelRequest:self.request];
    self.request = nil;
}

/*
 * prepareForReuse — a card scrolled out of view wants no thumbnail.
 */
- (void)
prepareForReuse
{
    [super prepareForReuse];
    [self cancel_request];
}

/*
 * dealloc — stops the thumbnail of a grid that is going away.
 */
- (void)
dealloc
{
    if (_request) [QLThumbnailGenerator.sharedGenerator cancelRequest:_request];
}

/*
 * show_picture:scaling: — puts an image in the card.
 *
 * Inputs:
 *   image   — the image
 *   scaling — how it fits the square
 */
- (void)
show_picture:(NSImage *)image scaling:(NSImageScaling)scaling
{
    self.imageView.imageScaling = scaling;
    self.imageView.image        = image;
}

/*
 * request_thumbnail:key:scale: — has Quick Look make the item's thumbnail in
 * the background, then keeps it and shows it, if the card still shows that
 * item. With no thumbnail to be had (a damaged image) the icon stays.
 *
 * Inputs:
 *   item  — the image file
 *   key   — its thumbnail_key
 *   scale — pixels per point
 */
- (void)
request_thumbnail:(files_item *)item key:(NSString *)key scale:(CGFloat)scale
{
    QLThumbnailGenerationRequest *request = [[QLThumbnailGenerationRequest alloc]
        initWithFileAtURL:item.url
                     size:NSMakeSize(files_grid_picture_size, files_grid_picture_size)
                    scale:scale
      representationTypes:QLThumbnailGenerationRequestRepresentationTypeThumbnail];
    self.request = request;

    __weak files_card *ws = self;
    [QLThumbnailGenerator.sharedGenerator
        generateBestRepresentationForRequest:request
        completionHandler:^(QLThumbnailRepresentation *rep, NSError *err) {
            NSImage *image = rep.NSImage;
            if (image) {
                NSUInteger bytes = CGImageGetBytesPerRow(rep.CGImage) * CGImageGetHeight(rep.CGImage);
                [thumbnail_cache() setObject:image forKey:key cost:bytes];
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                files_card *s = ws;
                if (!s || s.request != request) return;
                s.request = nil;
                if (image) [s show_picture:image scaling:NSImageScaleProportionallyDown];
            });
        }];
}

/*
 * show:icon:scale: — makes this the card of an item: its name, and its
 * thumbnail if it is an image, else its icon.
 *
 * Inputs:
 *   item  — the item
 *   icon  — its icon
 *   scale — pixels per point of the screen the grid is on
 */
- (void)
show:(files_item *)item icon:(NSImage *)icon scale:(CGFloat)scale
{
    [self cancel_request];
    self.is_folder             = item.is_dir && !item.is_package;
    self.textField.stringValue = item.name;
    self.view.toolTip          = item.name;      /* the card may cut it short */

    BOOL is_image      = !item.is_dir && [item.type conformsToType:UTTypeImage];
    NSString *key      = is_image ? thumbnail_key(item, scale) : nil;
    NSImage *thumbnail = key ? [thumbnail_cache() objectForKey:key] : nil;
    if (thumbnail) {
        [self show_picture:thumbnail scaling:NSImageScaleProportionallyDown];
        return;
    }
    [self show_picture:icon scaling:NSImageScaleProportionallyUpOrDown];
    if (is_image) [self request_thumbnail:item key:key scale:scale];
}

@end

/* ── The grid ────────────────────────────────────────────────────────── */

@implementation files_grid_view

/*
 * init_with_frame: — builds the grid and its layout.
 * Inputs/output are documented in grid_view.h.
 */
- (instancetype)
init_with_frame:(NSRect)frame
{
    if (!(self = [super initWithFrame:frame])) return nil;
    NSCollectionViewFlowLayout *layout = [[NSCollectionViewFlowLayout alloc] init];
    layout.itemSize = NSMakeSize(files_grid_picture_size + 2 * card_pad,
                                 files_grid_picture_size + card_name_h + 2 * card_pad);
    layout.minimumInteritemSpacing = card_gap;
    layout.minimumLineSpacing      = card_gap;
    layout.sectionInset            = NSEdgeInsetsMake(card_gap, card_gap, card_gap, card_gap);
    self.collectionViewLayout      = layout;
    self.selectable                = YES;
    self.allowsMultipleSelection   = YES;
    self.backgroundColors          = @[NSColor.controlBackgroundColor];
    [self registerClass:files_card.class forItemWithIdentifier:card_ident];
    return self;
}

/*
 * card_for:item:icon: — a card showing item.
 * Inputs/output are documented in grid_view.h.
 */
- (NSCollectionViewItem *)
card_for:(NSIndexPath *)path item:(files_item *)item icon:(NSImage *)icon
{
    files_card *card = [self makeItemWithIdentifier:card_ident forIndexPath:path];
    CGFloat scale    = self.window.backingScaleFactor;
    [card show:item icon:icon scale:scale > 0 ? scale : 2.0];
    return card;
}

/*
 * mouseDown: — a plain click on an item not yet selected selects it at once
 * (NSCollectionView waits for the button to come up); shared_grid then
 * handles the click as usual (drags, double-clicks). ⌘- and ⇧-clicks, and
 * clicks on a selected item, whose selection may be about to be dragged,
 * are left alone.
 *
 * Inputs:
 *   event — the mouse-down event
 */
- (void)
mouseDown:(NSEvent *)event
{
    NSEventModifierFlags mods = event.modifierFlags & (NSEventModifierFlagCommand |
                                                       NSEventModifierFlagShift |
                                                       NSEventModifierFlagControl);
    NSIndexPath *path = [self indexPathForItemAtPoint:
        [self convertPoint:event.locationInWindow fromView:nil]];
    if (mods == 0 && event.clickCount == 1 && path &&
        ![self.selectionIndexPaths containsObject:path]) {
        self.selectionIndexPaths = [NSSet setWithObject:path];
        if (self.select_handler) self.select_handler();
    }
    [super mouseDown:event];
}

/*
 * keyDown: — moving about and Return stay in the grid; every other key goes
 * to key_handler.
 *
 * Inputs:
 *   event — the key-down event
 */
- (void)
keyDown:(NSEvent *)event
{
    NSString *chars = event.charactersIgnoringModifiers;
    unichar key     = chars.length > 0 ? [chars characterAtIndex:0] : 0;
    switch (key) {
    case NSUpArrowFunctionKey:
    case NSDownArrowFunctionKey:
    case NSLeftArrowFunctionKey:
    case NSRightArrowFunctionKey:
    case NSPageUpFunctionKey:
    case NSPageDownFunctionKey:
    case NSHomeFunctionKey:
    case NSEndFunctionKey:
    case NSEnterCharacter:
    case '\r':
        [super keyDown:event];
        return;
    default:
        if (self.key_handler) self.key_handler(event);
    }
}

@end
