/*
 * vault_ui — what Vault's interface code shares that lib/shared_ui does
 * not offer.
 *
 * Vault's windows and views were Interface Builder files in MacPass; they
 * are now built in code, each by its own controller's -loadView or
 * -loadWindow. Their translations stayed where they were: one .strings
 * table per former interface file (resources/<lang>.lproj/<Name>.strings),
 * keyed by the Interface Builder object ID and property, such as
 * "2VP-vB-IeX.title". VAULT_UI_STRING looks a string up there, so every
 * language MacPass shipped still works without re-translating.
 */

#import <Cocoa/Cocoa.h>

/*
 * VAULT_UI_STRING — a localized interface string from a former interface
 * file's table.
 *
 * Inputs:
 *   table   — the table: the interface file's name, such as @"MainMenu"
 *   key     — the object ID and property, such as @"2VP-vB-IeX.title"
 *   english — the English text, used where a language has no translation
 *
 * Output: the string in the user's language.
 */
#define VAULT_UI_STRING(table, key, english) \
    NSLocalizedStringWithDefaultValue(key, table, NSBundle.mainBundle, english, @"")

/*
 * The builders below make the controls MacPass's interface files drew, in
 * the look those files gave them. Every view they return is laid out by
 * Auto Layout (translatesAutoresizingMaskIntoConstraints is off) unless its
 * comment says otherwise; the caller adds it to a view and constrains it.
 * AppKit's own content-hugging defaults (labels 251/750, fields, buttons
 * and pop-ups 250/750) already match the interface files', so the builders
 * leave them alone.
 */

/*
 * vault_ui_label — a one-line, read-only label in the system font.
 *
 * Inputs:
 *   text — the label's text
 *
 * Output: the label.
 */
NSTextField *vault_ui_label(NSString *text);

/*
 * vault_ui_caption — a small grey caption over or beside a control (the
 * inspector's "Username", the builders' "Autotype Sequence"): small system
 * font, disabled text colour.
 *
 * Inputs:
 *   text — the caption
 *
 * Output: the label.
 */
NSTextField *vault_ui_caption(NSString *text);

/*
 * vault_ui_note — small read-only text that wraps: a setting's
 * explanation, an error under a field, a report's finding. Unlike
 * shared_ui_note it keeps MacPass's small system font and label colour.
 *
 * Inputs:
 *   text  — the text; may be empty and set later
 *   width — where it wraps when the window is sized from its content, in
 *           points; 0 leaves the width to the constraints around it
 *
 * Output: the label.
 */
NSTextField *vault_ui_note(NSString *text, CGFloat width);

/*
 * vault_ui_field — set a newly made text field up as a bezeled, one-line
 * entry field in the system font that scrolls rather than wraps and sends
 * its action when editing ends. Taking the field rather than a class lets a
 * caller swap its cell first and give it a starting frame.
 *
 * Inputs:
 *   field    — the field, of any NSTextField class
 *   editable — whether the user can type in it (it is selectable either way)
 *
 * Output: field.
 */
NSTextField *vault_ui_field(NSTextField *field, BOOL editable);

/*
 * vault_ui_password_field — an editable password field: a
 * HNHUISecureTextField set up by vault_ui_field, in 13 point Menlo, that
 * takes Roman input only.
 *
 * Inputs:
 *   placeholder — shown while the field is empty; may be nil
 *
 * Output: the field.
 */
NSTextField *vault_ui_password_field(NSString *placeholder);

/*
 * vault_ui_popup — a pop-up button (not a pull-down) with a menu of items.
 *
 * Inputs:
 *   titles — the items' titles, in order; nil or empty for a menu set later
 *   tags   — each item's tag, as many as titles; nil leaves the tags 0
 *
 * Output: the pop-up button.
 */
NSPopUpButton *vault_ui_popup(NSArray<NSString *> *titles, NSArray<NSNumber *> *tags);

/*
 * vault_ui_button — a button with a title or an image, sending an action.
 *
 * Inputs:
 *   title   — its title; nil for an image-only button
 *   image   — its image, shown alone; nil for a titled button
 *   target  — receives the action; nil sends it up the responder chain
 *   action  — sent on a click; NULL for none
 *   bezel   — its bezel style
 *   toggles — YES for a push-on/push-off button that stays in on its state,
 *             NO for a momentary push button
 *
 * Output: the button.
 */
NSButton *vault_ui_button(NSString *title, NSImage *image, id target, SEL action, NSBezelStyle bezel, BOOL toggles);

/*
 * vault_ui_add_views — add views to a parent for Auto Layout: each gets
 * translatesAutoresizingMaskIntoConstraints off and becomes a subview.
 *
 * Inputs:
 *   parent — the view to add them to
 *   views  — the views, in drawing order (later ones on top)
 */
void vault_ui_add_views(NSView *parent, NSArray<NSView *> *views);

/*
 * vault_ui_text_cell — a table cell view showing one line of text,
 * truncated at the tail, centred vertically 3 points in from each side,
 * after an optional image. The cell view itself is placed by the table.
 *
 * Inputs:
 *   identifier  — the cell view's identifier, for makeViewWithIdentifier:
 *   text_class  — the class of its text field: NSTextField.class, or a
 *                 subclass such as NSSecureTextField.class; it is set up
 *                 as a label (no bezel or background, not editable)
 *   image_size  — the side of a square image view before the text, 8
 *                 points from it; 0 for no image view
 *
 * Output: the cell view, its textField (and imageView) set.
 */
NSTableCellView *vault_ui_text_cell(NSUserInterfaceItemIdentifier identifier, Class text_class, CGFloat image_size);

/*
 * vault_ui_column — a table column the user can resize and the table
 * sizes, its header left-aligned.
 *
 * Inputs:
 *   identifier — the column's identifier
 *   title      — its header; nil for none
 *   width      — its width
 *   min_width  — the narrowest it may get
 *   max_width  — the widest it may get
 *
 * Output: the column.
 */
NSTableColumn *vault_ui_column(NSUserInterfaceItemIdentifier identifier, NSString *title,
                               CGFloat width, CGFloat min_width, CGFloat max_width);

/*
 * vault_ui_load_window — load a window controller's window built in code
 * the first time it is asked for. NSWindowController loads a window lazily
 * only from an interface file; a controller that builds its window in
 * -loadWindow overrides -window to call this, then returns super.window:
 *
 *   - (NSWindow *)window {
 *     vault_ui_load_window(self, &_window_loaded);
 *     return super.window;
 *   }
 *
 * It runs -loadWindow, then -windowDidLoad, once; a controller with more to
 * do after its window loads does it when this returns YES. The flag is set first, so
 * code in either that asks for self.window gets the window (or nil) rather
 * than loading it again. A C function rather than a shared superclass
 * because the controllers derive from different classes
 * (NSWindowController, HNHUISheetWindowController).
 *
 * Inputs:
 *   controller — the window controller
 *   loaded     — the controller's own flag, NO until the window is loaded
 *
 * Output: YES if it loaded the window just now, NO if it was loaded before.
 */
BOOL vault_ui_load_window(NSWindowController *controller, BOOL *loaded);
