/*
 * context_editor.h — the text of the context file selected, to read and to
 * change.  Changes are kept, file by file, until they are saved: looking at
 * another file loses nothing.
 */
#import <Cocoa/Cocoa.h>

@interface context_editor : NSObject

/* The editor's view, to place in the window. */
@property (nonatomic, readonly) NSView *view;

/* The file shown; nil for none. */
@property (nonatomic, readonly, copy) NSString *path;

/* The files with changes not saved. */
@property (nonatomic, readonly) NSSet<NSString *> *edited;

/* Called when edited changes. */
@property (nonatomic, copy) void (^edited_changed)(void);

/*
 * init — the editor, showing no file.
 *
 * Output: the editor.
 */
- (instancetype)init;

/*
 * show: — show a file, with the changes made to it earlier if they were not
 * saved.
 *
 * Inputs:
 *   path — the file, or nil for none
 */
- (void)show:(NSString *)path;

/*
 * save: — save the file shown.  Asks first if the file has changed on disk
 * since it was read, or if it is JSON that would not parse, which Claude Code
 * would ignore whole.
 *
 * Inputs:
 *   window — the window to ask over
 */
- (void)save:(NSWindow *)window;

/*
 * revert — drop the changes made to the file shown and read it again.
 */
- (void)revert;

/*
 * forget: — drop the changes made to a file: it is gone.
 *
 * Inputs:
 *   path — the file
 */
- (void)forget:(NSString *)path;

@end
