/*
 * drop_view.h — the dropzone: a dotted outline that takes apps dropped on it.
 */
#import <Cocoa/Cocoa.h>

@interface drop_view : NSView
@property BOOL enabled;                                   /* NO refuses drops: something is being deleted */
@property (copy) void (^on_drop)(NSArray<NSString *> *paths);  /* the deletable apps in a drop, at least one */
@end
