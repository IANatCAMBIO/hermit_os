/*
 * card_images.m — the card pictures. Each card's character is rendered once
 * into an 8-bit alpha mask at the highest screen scale (a quarter of the
 * memory of a full-colour picture). On the board a card is a layer whose
 * white body and edge are layer properties, with a sublayer of the card's
 * colour cut to the shared mask; off the board (the win cascade, the app
 * icon) the same body, mask and colour are drawn with Core Graphics.
 */
#import "card_images.h"

#include "game.h"

#define CARD_CORNER_RADIUS 3.0 /* of the edge's centre line */
#define CARD_EDGE_WIDTH 1.0
#define CARD_EDGE_ALPHA 0.35

/*
 * card_line — a one-character line of text in the card font.
 *
 * Inputs:
 *   card — 0..51 for a face, CARD_BACK for the back
 *
 * Output:
 *   a new CTLine the caller releases.
 */
static CTLineRef
card_line(int card)
{
    uint32_t codepoint = card == CARD_BACK ? CARD_BACK_CODEPOINT : card_codepoint((uint8_t)card);
    uint32_t le = NSSwapHostIntToLittle(codepoint);
    NSString *string = [[NSString alloc] initWithBytes:&le length:sizeof(le) encoding:NSUTF32LittleEndianStringEncoding];
    NSAttributedString *text = [[NSAttributedString alloc]
        initWithString:string
            attributes:@{ NSFontAttributeName : [NSFont systemFontOfSize:CARD_FONT_SIZE] }];

    return CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)text);
}

/* Where every character is drawn: its advance is centred on pen_x and it
 * sits on baseline_y (both in points, y up from the card's bottom edge). */
struct card_geometry {
    NSSize card;
    CGFloat pen_x;
    CGFloat baseline_y;
};

/*
 * card_geometry — the union of the ink (drawn pixels) of all 53 card
 * characters, each centred on a common pen position, then the card sized to
 * that ink plus CARD_LABEL_INSET per side with the ink centred. The
 * playing-card characters come from a fallback font whose ink sits well
 * below the system font's line box, so sizing to the ink rather than the
 * line keeps the rank visible under the next card in a fanned column.
 *
 * Output:
 *   the geometry; computed once.
 */
static struct card_geometry
card_geometry(void)
{
    static struct card_geometry geo;
    static dispatch_once_t once;

    dispatch_once(&once, ^{
        CGRect ink = CGRectNull;

        for (int card = 0; card <= CARD_BACK; card++) {
            CTLineRef line = card_line(card);
            CGFloat advance = CTLineGetTypographicBounds(line, NULL, NULL, NULL);

            ink = CGRectUnion(ink, CGRectOffset(CTLineGetImageBounds(line, NULL), -advance / 2, 0));
            CFRelease(line);
        }
        geo.card = NSMakeSize(ceil(CGRectGetWidth(ink)) + 2 * CARD_LABEL_INSET,
                              ceil(CGRectGetHeight(ink)) + 2 * CARD_LABEL_INSET);
        /* Centre the ink, so rounding the card up to whole points splits
         * evenly between the two sides instead of all landing on one. */
        geo.pen_x = (geo.card.width - CGRectGetWidth(ink)) / 2 - CGRectGetMinX(ink);
        geo.baseline_y = (geo.card.height - CGRectGetHeight(ink)) / 2 - CGRectGetMinY(ink);
    });
    return geo;
}

/*
 * card_size — size of every card: the characters' drawn area plus
 * CARD_LABEL_INSET on each side.
 *
 * Output:
 *   the card size in points.
 */
NSSize
card_size(void)
{
    return card_geometry().card;
}

/*
 * card_image_scale — pixels per point of the card masks: the highest
 * backing scale of any attached screen, so cards stay sharp on Retina and
 * are simply downsampled on a standard display.
 *
 * Output:
 *   the scale, at least 1.
 */
CGFloat
card_image_scale(void)
{
    static CGFloat scale;
    static dispatch_once_t once;

    dispatch_once(&once, ^{
        scale = 1.0;
        for (NSScreen *screen in NSScreen.screens) {
            scale = MAX(scale, screen.backingScaleFactor);
        }
    });
    return scale;
}

/*
 * card_color — the colour of a card's character.
 *
 * Inputs:
 *   card — 0..51 for a face, CARD_BACK for the back
 *
 * Output:
 *   blue for the back, red for hearts and diamonds, black otherwise.
 */
static NSColor *
card_color(int card)
{
    if (card == CARD_BACK) {
        return [NSColor systemBlueColor];
    }
    return card_is_red((uint8_t)card) ? [NSColor systemRedColor] : [NSColor blackColor];
}

/*
 * mask_render — draw one card's character into a new alpha-only bitmap.
 * The character is drawn twice: the cards were first rendered through a
 * text field that composited its text twice, and drawing twice keeps that
 * slightly bolder edge (coverage 1 - (1 - a)^2) so the cards look the same.
 *
 * Inputs:
 *   card  — 0..51 for a face, CARD_BACK for the back
 *   scale — pixels per point
 *
 * Output:
 *   a mask of card_size() points at that scale, opaque where the character
 *   is drawn; the caller releases it.
 */
static CGImageRef
mask_render(int card, CGFloat scale)
{
    struct card_geometry geo = card_geometry();
    CGContextRef ctx = CGBitmapContextCreate(NULL, (size_t)ceil(geo.card.width * scale),
                                             (size_t)ceil(geo.card.height * scale), 8, 0, NULL,
                                             (CGBitmapInfo)kCGImageAlphaOnly);
    CTLineRef line = card_line(card);
    CGFloat advance = CTLineGetTypographicBounds(line, NULL, NULL, NULL);

    CGContextScaleCTM(ctx, scale, scale);
    for (int pass = 0; pass < 2; pass++) {
        CGContextSetTextPosition(ctx, geo.pen_x - advance / 2, geo.baseline_y);
        CTLineDraw(line, ctx);
    }
    CFRelease(line);

    CGImageRef mask = CGBitmapContextCreateImage(ctx);

    CGContextRelease(ctx);
    return mask;
}

/*
 * card_mask — one card's character mask at the screen scale, rendered on
 * first use.
 *
 * Inputs:
 *   card — 0..51 for a face, CARD_BACK for the back
 *
 * Output:
 *   a mask owned by this module; valid for the life of the app.
 */
static CGImageRef
card_mask(int card)
{
    static CGImageRef masks[CARD_BACK + 1];

    if (masks[card] == NULL) {
        masks[card] = mask_render(card, card_image_scale());
    }
    return masks[card];
}

/*
 * card_layer_new — an empty card for the board: the white body with its
 * grey edge, and a sublayer for the character that card_layer_show fills.
 *
 * Output:
 *   a new layer of card_size(); show a card in it before display.
 */
CALayer *
card_layer_new(void)
{
    NSRect bounds = { NSZeroPoint, card_size() };
    CALayer *layer = [CALayer layer];
    CALayer *glyph = [CALayer layer];
    CALayer *mask = [CALayer layer];

    layer.bounds = bounds;
    layer.backgroundColor = NSColor.whiteColor.CGColor;
    /* Core Animation strokes the edge inside the bounds, so its outer
     * corner is half the edge width beyond the centre-line radius. */
    layer.cornerRadius = CARD_CORNER_RADIUS + CARD_EDGE_WIDTH / 2;
    layer.borderWidth = CARD_EDGE_WIDTH;
    layer.borderColor = [NSColor colorWithWhite:0.0 alpha:CARD_EDGE_ALPHA].CGColor;
    mask.frame = bounds;
    mask.contentsScale = card_image_scale();
    glyph.frame = bounds;
    glyph.mask = mask;
    [layer addSublayer:glyph];
    return layer;
}

/*
 * card_layer_show — show one card in a layer from card_layer_new.
 *
 * Inputs:
 *   layer — the card layer
 *   card  — 0..51 for a face, CARD_BACK for the back
 */
void
card_layer_show(CALayer *layer, int card)
{
    CALayer *glyph = layer.sublayers.firstObject;

    glyph.backgroundColor = card_color(card).CGColor;
    glyph.mask.contents = (__bridge id)card_mask(card);
}

/*
 * draw_with_mask — draw a card body and its character with Core Graphics.
 *
 * Inputs:
 *   ctx  — context to draw into, y up
 *   card — 0..51 for a face, CARD_BACK for the back
 *   rect — the card's rectangle in ctx's coordinates
 *   mask — the card's character mask, at any scale
 */
static void
draw_with_mask(CGContextRef ctx, int card, CGRect rect, CGImageRef mask)
{
    CGPathRef body = CGPathCreateWithRoundedRect(CGRectInset(rect, CARD_EDGE_WIDTH / 2, CARD_EDGE_WIDTH / 2),
                                                 CARD_CORNER_RADIUS, CARD_CORNER_RADIUS, NULL);

    CGContextSaveGState(ctx);
    CGContextAddPath(ctx, body);
    CGContextSetFillColorWithColor(ctx, NSColor.whiteColor.CGColor);
    CGContextFillPath(ctx);
    CGContextAddPath(ctx, body);
    CGContextSetLineWidth(ctx, CARD_EDGE_WIDTH);
    CGContextSetStrokeColorWithColor(ctx, [NSColor colorWithWhite:0.0 alpha:CARD_EDGE_ALPHA].CGColor);
    CGContextStrokePath(ctx);
    CGContextClipToMask(ctx, rect, mask);
    CGContextSetFillColorWithColor(ctx, card_color(card).CGColor);
    CGContextFillRect(ctx, rect);
    CGContextRestoreGState(ctx);
    CGPathRelease(body);
}

/*
 * card_draw — draw a card with Core Graphics from its screen-scale mask.
 *
 * Inputs:
 *   ctx  — context to draw into, y up
 *   card — 0..51 for a face, CARD_BACK for the back
 *   rect — the card's rectangle in ctx's coordinates
 */
void
card_draw(CGContextRef ctx, int card, CGRect rect)
{
    draw_with_mask(ctx, card, rect, card_mask(card));
}

/*
 * card_render — draw one card into a new bitmap at any scale, for the app
 * icon. The mask is rendered at that scale too, never scaled up.
 *
 * Inputs:
 *   card  — 0..51 for a face, CARD_BACK for the back
 *   scale — pixels per point
 *
 * Output:
 *   a bitmap of card_size() points at that scale.
 */
NSBitmapImageRep *
card_render(int card, CGFloat scale)
{
    NSSize size = card_size();
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                                                                     pixelsWide:(NSInteger)ceil(size.width * scale)
                                                                     pixelsHigh:(NSInteger)ceil(size.height * scale)
                                                                  bitsPerSample:8
                                                                samplesPerPixel:4
                                                                       hasAlpha:YES
                                                                       isPlanar:NO
                                                                 colorSpaceName:NSDeviceRGBColorSpace
                                                                    bytesPerRow:0
                                                                   bitsPerPixel:0];
    CGImageRef mask = mask_render(card, scale);

    rep.size = size;
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
    draw_with_mask(NSGraphicsContext.currentContext.CGContext, card, CGRectMake(0, 0, size.width, size.height), mask);
    [NSGraphicsContext restoreGraphicsState];
    CGImageRelease(mask);
    return rep;
}
