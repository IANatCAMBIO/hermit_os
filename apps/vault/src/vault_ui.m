/*
 * vault_ui — the interface builders Vault's controllers share.
 * Inputs and outputs of each function are documented in vault_ui.h.
 */

#import "vault_ui.h"
#import "shared_ui.h"

#import <HNHUi/HNHUi.h>

/*
 * vault_ui_label — a one-line label for Auto Layout.
 */
NSTextField *
vault_ui_label(NSString *text)
{
  NSTextField *label = [NSTextField labelWithString:text];
  label.translatesAutoresizingMaskIntoConstraints = NO;
  return label;
}

/*
 * vault_ui_caption — a small grey label.
 */
NSTextField *
vault_ui_caption(NSString *text)
{
  NSTextField *label = vault_ui_label(text);
  label.controlSize = NSControlSizeSmall;
  label.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
  label.textColor = NSColor.disabledControlTextColor;
  return label;
}

/*
 * vault_ui_note — small wrapping text.
 */
NSTextField *
vault_ui_note(NSString *text, CGFloat width)
{
  NSTextField *note = [NSTextField wrappingLabelWithString:text];
  note.translatesAutoresizingMaskIntoConstraints = NO;
  note.selectable = NO;
  note.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
  note.preferredMaxLayoutWidth = width;
  return note;
}

/*
 * vault_ui_field — a bezeled one-line entry field.
 */
NSTextField *
vault_ui_field(NSTextField *field, BOOL editable)
{
  field.translatesAutoresizingMaskIntoConstraints = NO;
  field.editable = editable;
  field.selectable = YES;
  field.bezeled = YES;
  field.drawsBackground = YES;
  field.usesSingleLineMode = YES;
  field.lineBreakMode = NSLineBreakByClipping;
  field.cell.scrollable = YES;
  field.cell.sendsActionOnEndEditing = YES;
  field.font = [NSFont systemFontOfSize:NSFont.systemFontSize];
  return field;
}

/*
 * vault_ui_password_field — a Menlo, Roman-only secure field.
 */
NSTextField *
vault_ui_password_field(NSString *placeholder)
{
  NSTextField *field = vault_ui_field([[HNHUISecureTextField alloc] initWithFrame:NSMakeRect(0, 0, 200, 21)], YES);
  field.font = [NSFont fontWithName:@"Menlo-Regular" size:13];
  field.placeholderString = placeholder;
  ((NSTextFieldCell *)field.cell).allowedInputSourceLocales = @[ NSAllRomanInputSourcesLocaleIdentifier ];
  return field;
}

/*
 * vault_ui_popup — a pop-up button with titled, tagged items.
 */
NSPopUpButton *
vault_ui_popup(NSArray<NSString *> *titles, NSArray<NSNumber *> *tags)
{
  NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
  popup.translatesAutoresizingMaskIntoConstraints = NO;
  for(NSUInteger index = 0; index < titles.count; index++) {
    [popup addItemWithTitle:titles[index]];
    popup.lastItem.tag = tags ? tags[index].integerValue : 0;
  }
  return popup;
}

/*
 * vault_ui_button — a titled or image-only button.
 */
NSButton *
vault_ui_button(NSString *title, NSImage *image, id target, SEL action, NSBezelStyle bezel, BOOL toggles)
{
  NSButton *button = image
    ? [NSButton buttonWithImage:image target:target action:action]
    : [NSButton buttonWithTitle:title target:target action:action];
  button.translatesAutoresizingMaskIntoConstraints = NO;
  button.bezelStyle = bezel;
  if(image) {
    button.imagePosition = NSImageOnly;
    button.imageScaling = NSImageScaleProportionallyDown;
  }
  if(toggles) {
    [button setButtonType:NSButtonTypePushOnPushOff];
  }
  return button;
}

/*
 * vault_ui_add_views — subviews for Auto Layout.
 */
void
vault_ui_add_views(NSView *parent, NSArray<NSView *> *views)
{
  for(NSView *view in views) {
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [parent addSubview:view];
  }
}

/*
 * vault_ui_text_cell — a cell view with a line of text and an optional
 * image.
 */
NSTableCellView *
vault_ui_text_cell(NSUserInterfaceItemIdentifier identifier, Class text_class, CGFloat image_size)
{
  NSTableCellView *cell = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 100, 17)];
  cell.identifier = identifier;

  NSTextField *text_field = [[text_class alloc] initWithFrame:NSZeroRect];
  text_field.translatesAutoresizingMaskIntoConstraints = NO;
  text_field.bezeled = NO;
  text_field.drawsBackground = NO;
  text_field.editable = NO;
  text_field.selectable = NO;
  text_field.usesSingleLineMode = YES;
  text_field.lineBreakMode = NSLineBreakByTruncatingTail;
  [text_field setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
  [cell addSubview:text_field];
  cell.textField = text_field;

  NSLayoutXAxisAnchor *leading = cell.leadingAnchor;
  CGFloat inset = 3;
  if(image_size > 0) {
    NSImageView *image_view = shared_ui_image_view(nil, image_size, image_size);
    image_view.refusesFirstResponder = YES;
    [cell addSubview:image_view];
    cell.imageView = image_view;
    [NSLayoutConstraint activateConstraints:@[
      [image_view.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:3],
      [image_view.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
    ]];
    leading = image_view.trailingAnchor;
    inset = 8;
  }
  [NSLayoutConstraint activateConstraints:@[
    [text_field.leadingAnchor constraintEqualToAnchor:leading constant:inset],
    [cell.trailingAnchor constraintEqualToAnchor:text_field.trailingAnchor constant:3],
    [text_field.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
  ]];
  return cell;
}

/*
 * vault_ui_column — a resizable table column.
 */
NSTableColumn *
vault_ui_column(NSUserInterfaceItemIdentifier identifier, NSString *title,
                CGFloat width, CGFloat min_width, CGFloat max_width)
{
  NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:identifier];
  if(title) {
    column.title = title;
  }
  column.width = width;
  column.minWidth = min_width;
  column.maxWidth = max_width;
  column.resizingMask = NSTableColumnAutoresizingMask | NSTableColumnUserResizingMask;
  column.headerCell.alignment = NSTextAlignmentLeft;
  return column;
}

/*
 * vault_ui_load_window — -loadWindow and -windowDidLoad, once.
 */
BOOL
vault_ui_load_window(NSWindowController *controller, BOOL *loaded)
{
  if(*loaded) {
    return NO;
  }
  *loaded = YES;
  [controller loadWindow];
  [controller windowDidLoad];
  return YES;
}
