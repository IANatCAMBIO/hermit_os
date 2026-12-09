/*
 * card_images.h — the 53 cards (52 faces and the back): a rounded white
 * body with the card's Unicode character in red, black or blue. Only the
 * character's shape is cached, as one 8-bit mask per card shared by every
 * layer that shows it; the body and the colour are drawn by Core Animation.
 */
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>

#define CARD_FONT_SIZE 115.0
#define CARD_LABEL_INSET 3.0
#define CARD_BACK 52 /* card index of the back; 0..51 are faces */

NSSize card_size(void);
CGFloat card_image_scale(void);
CALayer *card_layer_new(void);
void card_layer_show(CALayer *layer, int card);
void card_draw(CGContextRef ctx, int card, CGRect rect);
NSBitmapImageRep *card_render(int card, CGFloat scale);
