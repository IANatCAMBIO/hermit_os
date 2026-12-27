/*
 * connection_inspector.m — see connection_inspector.h.
 */
#import "connection_inspector.h"

#import <MapKit/MapKit.h>

#import "connection_summary.h"
#import "ip_location.h"
#import "shared_ui.h"
#import "utilities.h"

#include "look.h"
#include "port_names.h"

/* The facts, from the top: a value under its caption. */
static const struct {
    NSString *__unsafe_unretained ident;
    NSString *__unsafe_unretained title;
} facts[] = {
    { @"program",  @"Program" },
    { @"file",     @"File" },
    { @"state",    @"Status" },
    { @"address",  @"Address" },
    { @"host",     @"Name of the address" },
    { @"port",     @"Port" },
    { @"use",      @"Common use of the port" },
    { @"source",   @"This Mac’s address" },
    { @"sockets",  @"Open connections" },
    { @"received", @"Received" },
    { @"sent",     @"Sent" },
    { @"first",    @"First seen" },
    { @"last",     @"Last active" },
};

static NSString *const time_format = @"MMM d, HH:mm:ss";

/*
 * set_text — change a label only if its text is another one: a label that is
 * set is laid out again, and most stay the same from one reading to the next.
 *
 * Inputs:
 *   label — the label
 *   text  — the text; nil hides the view
 *   view  — what to hide: the label or what holds it
 */
static void
set_text(NSTextField *label, NSString *text, NSView *view)
{
    if (text != nil && ![label.stringValue isEqualToString:text]) {
        label.stringValue = text;
    }
    if (view.hidden != (text == nil)) {
        view.hidden = text == nil;
    }
}

/*
 * look_up — something found out on a click: the button, and what came of it.
 */
@interface look_up : NSObject
@property (nonatomic) NSButton *button;
@property (nonatomic) NSTextField *text;
@property (nonatomic) NSMapTable<connection *, NSString *> *notes;   /* "Asking…" or what went wrong */
@property (nonatomic) NSHashTable<connection *> *busy;
@end

@implementation look_up

/*
 * init_with_title:tip:target:action: — a button and an empty text.
 *
 * Inputs:
 *   title  — the button's words
 *   tip    — its hover text: what is sent where
 *   target — receives the action
 *   action — sent on a click
 *
 * Output:
 *   the look-up.
 */
- (instancetype)
init_with_title:(NSString *)title tip:(NSString *)tip target:(id)target action:(SEL)action
{
    self = [super init];
    if (self == nil) {
        return nil;
    }
    _button = [NSButton buttonWithTitle:title target:target action:action];
    _button.toolTip = tip;
    _text = [NSTextField wrappingLabelWithString:@""];
    _text.selectable = YES;
    _notes = [NSMapTable weakToStrongObjectsMapTable];
    _busy = [NSHashTable weakObjectsHashTable];
    return self;
}

/*
 * show:for: — the answer once there is one; before that the button, and
 * after a click how it goes.
 *
 * Inputs:
 *   answer     — the answer, or nil
 *   connection — whose; nil for none, which hides both
 */
- (void)
show:(NSString *)answer for:(connection *)connection
{
    _button.hidden = connection == nil || answer != nil || [_busy containsObject:connection];
    set_text(_text, connection == nil ? nil : answer ?: [_notes objectForKey:connection], _text);
}

/*
 * begin:note: — a question about a connection is on its way.
 *
 * Inputs:
 *   connection — the connection
 *   note       — what to say meanwhile
 */
- (void)
begin:(connection *)connection note:(NSString *)note
{
    [_busy addObject:connection];
    [_notes setObject:note forKey:connection];
}

/*
 * end:problem: — it has been answered, or not.
 *
 * Inputs:
 *   connection — the connection
 *   problem    — why not, or nil
 */
- (void)
end:(connection *)connection problem:(NSString *)problem
{
    [_busy removeObject:connection];
    [_notes setObject:problem ?: @"" forKey:connection];
}

@end

@implementation connection_inspector {
    id<connection_row> _row;
    NSTextField *_nothing;
    NSScrollView *_scroll;
    NSStackView *_column;
    look_up *_summary;
    look_up *_location;
    NSView *_map_box;
    MKMapView *_map;                                            /* only while it shows a place: it takes a
                                                                   lot of memory */
    connection *_on_map;
    NSMutableDictionary<NSString *, NSTextField *> *_values;    /* by fact */
}

/*
 * init — see connection_inspector.h.
 */
- (instancetype)
init
{
    NSView *document = [[SharedFlippedView alloc] initWithFrame:NSZeroRect];
    NSMutableArray<NSView *> *views = [NSMutableArray array];

    self = [super initWithFrame:NSMakeRect(0, 0, look_inspector_w, look_connections_h)];
    if (self == nil) {
        return nil;
    }
    _summary = [[look_up alloc] init_with_title:@"Summarize with Claude"
                                            tip:@"Sends the facts below, but for this Mac’s address, to Anthropic "
                                                 "through your Claude Code"
                                         target:self action:@selector(summarize:)];
    _location = [[look_up alloc] init_with_title:@"Show on Map"
                                             tip:@"Sends the address to ip-api.com, unencrypted, and loads the map "
                                                  "from Apple"
                                          target:self action:@selector(locate:)];
    _values = [NSMutableDictionary dictionary];
    _map_box = [[NSView alloc] initWithFrame:NSZeroRect];
    [views addObjectsFromArray:@[ _summary.button, _summary.text, _location.button, _map_box, _location.text ]];
    for (size_t i = 0; i < sizeof(facts) / sizeof(facts[0]); i++) {
        NSTextField *title = [NSTextField labelWithString:facts[i].title];
        NSTextField *value = [NSTextField wrappingLabelWithString:@""];

        title.textColor = NSColor.secondaryLabelColor;
        value.selectable = YES;
        value.lineBreakMode = NSLineBreakByCharWrapping;
        _values[facts[i].ident] = value;
        [views addObject:shared_ui_vstack(@[ title, value ], look_caption_gap)];
    }
    _column = shared_ui_vstack(views, look_inspector_gap);
    [document addSubview:_column];
    document.translatesAutoresizingMaskIntoConstraints = NO;
    _scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    _scroll.documentView = document;
    _scroll.hasVerticalScroller = YES;
    _scroll.autohidesScrollers = YES;
    _scroll.drawsBackground = NO;
    _scroll.translatesAutoresizingMaskIntoConstraints = NO;
    _nothing = [NSTextField labelWithString:@"Nothing selected"];
    _nothing.textColor = NSColor.secondaryLabelColor;
    _nothing.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:_scroll];
    [self addSubview:_nothing];
    shared_ui_pin_edges(_scroll, self);
    [NSLayoutConstraint activateConstraints:@[
        [document.topAnchor constraintEqualToAnchor:_scroll.contentView.topAnchor],
        [document.leadingAnchor constraintEqualToAnchor:_scroll.contentView.leadingAnchor],
        [document.trailingAnchor constraintEqualToAnchor:_scroll.contentView.trailingAnchor],
        [_column.topAnchor constraintEqualToAnchor:document.topAnchor constant:look_inspector_pad],
        [_column.leadingAnchor constraintEqualToAnchor:document.leadingAnchor constant:look_inspector_pad],
        [_column.trailingAnchor constraintEqualToAnchor:document.trailingAnchor constant:-look_inspector_pad],
        [_column.bottomAnchor constraintEqualToAnchor:document.bottomAnchor constant:-look_inspector_pad],
        [_map_box.heightAnchor constraintEqualToConstant:look_map_h],
        [_map_box.widthAnchor constraintEqualToAnchor:_column.widthAnchor],
        [_nothing.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [_nothing.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
    ]];
    for (NSTextField *text in [_values.allValues arrayByAddingObjectsFromArray:@[ _summary.text, _location.text ]]) {
        [text setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                       forOrientation:NSLayoutConstraintOrientationHorizontal];
        [text.widthAnchor constraintEqualToAnchor:_column.widthAnchor].active = YES;
    }
    shared_ui_use_ui_font(self);
    [self show:nil];
    return self;
}

/*
 * selected_connection — the connection shown.
 *
 * Output:
 *   the connection; nil for a program or nothing.
 */
- (connection *)
selected_connection
{
    return [(NSObject *)_row isKindOfClass:connection.class] ? (connection *)_row : nil;
}

/*
 * show: — see connection_inspector.h.
 */
- (void)
show:(id<connection_row>)row
{
    BOOL is_other = row != _row;

    _row = row;
    _nothing.hidden = row != nil;
    _scroll.hidden = row == nil;
    if (is_other && row != nil) {
        [_scroll.documentView scrollPoint:NSZeroPoint];
        [self show_fixed_facts];
        [self find_host];
    }
    if (row != nil) {
        [self show_moving_facts];
    }
    [self show_look_ups];
}

/*
 * show_fact:text: — one fact.
 *
 * Inputs:
 *   ident — the fact
 *   text  — its value; nil hides it
 */
- (void)
show_fact:(NSString *)ident text:(NSString *)text
{
    set_text(_values[ident], text, _values[ident].superview);
}

/*
 * show_fixed_facts — what does not change while a row is selected.
 */
- (void)
show_fixed_facts
{
    connection *connection = self.selected_connection;
    connection_program *program = connection.program ?: (connection_program *)_row;
    char service[64];
    char note[160];

    [self show_fact:@"program" text:program.name];
    [self show_fact:@"file" text:program.path.length > 0 ? program.path : nil];
    [self show_fact:@"address" text:connection.address];
    [self show_fact:@"source" text:connection.source];
    if (connection == nil) {
        [self show_fact:@"port" text:nil];
        [self show_fact:@"use" text:nil];
        [self show_fact:@"first" text:nil];
        return;
    }
    port_describe(connection.port, connection.protocol.UTF8String, service, sizeof(service), note, sizeof(note));
    [self show_fact:@"port" text:[NSString stringWithFormat:@"%d (%@)", connection.port, connection.protocol]];
    [self show_fact:@"use" text:@(note)];
    [self show_fact:@"first"
               text:connection.was_open_before
                        ? @"It was open before this window was"
                        : shared_ui_format_date((int64_t)connection.first_seen.timeIntervalSince1970, time_format)];
}

/*
 * show_moving_facts — what each reading can change.
 */
- (void)
show_moving_facts
{
    connection *connection = self.selected_connection;
    NSString *sent = connection_cell(_row, connection_column_sent);

    [self show_fact:@"state" text:connection_cell(_row, connection_column_state)];
    [self show_fact:@"sockets" text:connection_cell(_row, connection_column_sockets)];
    [self show_fact:@"received" text:connection_cell(_row, connection_column_received)];
    [self show_fact:@"sent"
               text:_row.sent_unknown ? [sent stringByAppendingString:@": a proxy on this Mac carries it, and macOS "
                                                                       "does not count all of what is sent"]
                                      : sent];
    [self show_fact:@"last"
               text:_row.last_active == nil ? @"Quiet since this window was opened"
                                            : connection_cell(_row, connection_column_last)];
    [self show_fact:@"host" text:connection == nil          ? nil
                               : connection.host == nil     ? @"Looking it up…"
                               : connection.host.length > 0 ? connection.host
                                                            : @"None"];
}

/*
 * show_look_ups — the summary and the map, or the buttons that ask for them.
 */
- (void)
show_look_ups
{
    connection *connection = self.selected_connection;
    NSDictionary *place = connection.location;
    NSArray<NSString *> *words = place == nil ? nil : @[ ip_location_place(place), ip_location_owner(place) ];

    [_summary show:connection.summary for:connection];
    [_location show:[words componentsJoinedByString:@"\n"] for:connection];
    _map_box.hidden = place == nil;
    if (place == nil) {
        [_map removeFromSuperview];
        _map = nil;
        _on_map = nil;
    } else if (connection != _on_map) {
        _on_map = connection;
        [self show_map:place];
    }
}

/*
 * show_map: — a pin at a place.
 *
 * Inputs:
 *   place — ip_location.h's answer
 */
- (void)
show_map:(NSDictionary *)place
{
    CLLocationCoordinate2D centre = CLLocationCoordinate2DMake([place[@"lat"] doubleValue],
                                                               [place[@"lon"] doubleValue]);
    MKPointAnnotation *pin = [[MKPointAnnotation alloc] init];

    if (!CLLocationCoordinate2DIsValid(centre)) {
        _map_box.hidden = YES;
        return;
    }
    if (_map == nil) {
        _map = [[MKMapView alloc] initWithFrame:_map_box.bounds];
        _map.translatesAutoresizingMaskIntoConstraints = NO;
        [_map_box addSubview:_map];
        shared_ui_pin_edges(_map, _map_box);
    }
    pin.coordinate = centre;
    pin.title = ip_location_place(place);
    [_map removeAnnotations:_map.annotations];
    [_map addAnnotation:pin];
    [_map setRegion:MKCoordinateRegionMake(centre, MKCoordinateSpanMake(look_map_degrees, look_map_degrees))
           animated:NO];
}

/*
 * find_host — look up the name of the address selected, once.
 */
- (void)
find_host
{
    connection *connection = self.selected_connection;
    NSString *address = connection.address;

    if (connection == nil || connection.host != nil) {
        return;
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *host = resolveAddress(address).firstObject ?: @"";

        dispatch_async(dispatch_get_main_queue(), ^{
            connection.host = host;
            [self show:self->_row];
        });
    });
}

/*
 * summarize: — Summarize with Claude.
 *
 * Inputs:
 *   sender — the button
 */
- (void)
summarize:(id)sender
{
    connection *connection = self.selected_connection;

    [_summary begin:connection note:@"Asking Claude…"];
    [self show_look_ups];
    connection_summarize(connection_facts(connection), ^(NSString *summary, NSString *problem) {
        connection.summary = summary;
        [self->_summary end:connection problem:problem];
        [self show_look_ups];
    });
}

/*
 * locate: — Show on Map.
 *
 * Inputs:
 *   sender — the button
 */
- (void)
locate:(id)sender
{
    connection *connection = self.selected_connection;

    [_location begin:connection note:@"Asking ip-api.com…"];
    [self show_look_ups];
    ip_location_find(connection.address, ^(NSDictionary *location, NSString *problem) {
        connection.location = location;
        [self->_location end:connection problem:problem];
        [self show_look_ups];
    });
}

@end
