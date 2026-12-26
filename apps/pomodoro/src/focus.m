/*
 * focus.m — see focus.h.
 *
 * Every identifier below is an AXIdentifier Control Center gives its own
 * controls.  They were read from macOS 26, and are what the code goes by:
 * never a position or a title.
 */
#import "focus.h"

#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>

#include <string.h>
#include <unistd.h>

#define CONTROL_CENTER_BUNDLE_ID   "com.apple.controlcenter"
#define MENU_EXTRA_IDENTIFIER      "com.apple.menuextra.controlcenter"
#define FOCUS_TILE_IDENTIFIER      "controlcenter-focus-modes"
#define DO_NOT_DISTURB_IDENTIFIER  "focus-mode-activity-com.apple.donotdisturb.mode.default"

/* How long to wait for the panel and its Focus list to appear. */
#define WAIT_TIMEOUT_SECONDS 3.0
#define WAIT_POLL_SECONDS    0.05

/*
 * copy_attribute — read one attribute of an accessibility element.
 *
 * Inputs:
 *   element   — the element
 *   attribute — attribute name, e.g. kAXChildrenAttribute
 *
 * Output:
 *   The attribute's value (caller releases), or NULL if unavailable.
 */
static CFTypeRef
copy_attribute(AXUIElementRef element, CFStringRef attribute)
{
    CFTypeRef value = NULL;
    if (AXUIElementCopyAttributeValue(element, attribute, &value) != kAXErrorSuccess) {
        return NULL;
    }
    return value;
}

/*
 * has_identifier — whether an element's AXIdentifier equals a string.
 *
 * Inputs:
 *   element    — the element
 *   identifier — the identifier to compare with
 *
 * Output:
 *   true on an exact match.
 */
static bool
has_identifier(AXUIElementRef element, const char *identifier)
{
    CFTypeRef value = copy_attribute(element, kAXIdentifierAttribute);
    if (value == NULL) {
        return false;
    }
    char buf[256] = "";
    bool match = CFGetTypeID(value) == CFStringGetTypeID() &&
        CFStringGetCString(value, buf, sizeof buf, kCFStringEncodingUTF8) &&
        strcmp(buf, identifier) == 0;
    CFRelease(value);
    return match;
}

/*
 * find_descendant — depth-first search of an element's subtree for an
 * AXIdentifier.
 *
 * Inputs:
 *   root       — element whose children are searched (root itself is not)
 *   identifier — the identifier wanted
 *
 * Output:
 *   The matching element (caller releases), or NULL.
 */
static AXUIElementRef
find_descendant(AXUIElementRef root, const char *identifier)
{
    CFArrayRef children = copy_attribute(root, kAXChildrenAttribute);
    if (children == NULL) {
        return NULL;
    }

    AXUIElementRef found = NULL;
    CFIndex count = CFArrayGetCount(children);
    for (CFIndex i = 0; i < count && found == NULL; i++) {
        AXUIElementRef child = (AXUIElementRef)CFArrayGetValueAtIndex(children, i);
        if (has_identifier(child, identifier)) {
            found = (AXUIElementRef)CFRetain(child);
        } else {
            found = find_descendant(child, identifier);
        }
    }
    CFRelease(children);
    return found;
}

/*
 * wait_for_control — poll Control Center's windows until a control with
 * the identifier appears or the timeout passes.
 *
 * Inputs:
 *   app        — Control Center's application element
 *   identifier — the control wanted
 *
 * Output:
 *   The control (caller releases), or NULL on timeout.
 */
static AXUIElementRef
wait_for_control(AXUIElementRef app, const char *identifier)
{
    for (double waited = 0; waited < WAIT_TIMEOUT_SECONDS; waited += WAIT_POLL_SECONDS) {
        CFArrayRef windows = copy_attribute(app, kAXWindowsAttribute);
        if (windows != NULL) {
            AXUIElementRef found = NULL;
            CFIndex count = CFArrayGetCount(windows);
            for (CFIndex i = 0; i < count && found == NULL; i++) {
                found = find_descendant((AXUIElementRef)CFArrayGetValueAtIndex(windows, i), identifier);
            }
            CFRelease(windows);
            if (found != NULL) {
                return found;
            }
        }
        usleep((useconds_t)(WAIT_POLL_SECONDS * 1e6));
    }
    return NULL;
}

/*
 * toggle_value — read a toggle button's on/off state.
 *
 * Inputs:
 *   toggle — an AXCheckBox-style element
 *   on     — receives the state
 *
 * Output:
 *   true if the value could be read.
 */
static bool
toggle_value(AXUIElementRef toggle, bool *on)
{
    CFTypeRef value = copy_attribute(toggle, kAXValueAttribute);
    if (value == NULL) {
        return false;
    }
    bool ok = true;
    if (CFGetTypeID(value) == CFNumberGetTypeID()) {
        int n = 0;
        CFNumberGetValue(value, kCFNumberIntType, &n);
        *on = n != 0;
    } else if (CFGetTypeID(value) == CFBooleanGetTypeID()) {
        *on = CFBooleanGetValue(value);
    } else {
        ok = false;
    }
    CFRelease(value);
    return ok;
}

/*
 * control_center_menu_extra — find Control Center's menu bar item.
 *
 * Inputs:
 *   app — Control Center's application element
 *
 * Output:
 *   The menu bar item (caller releases), or NULL.
 */
static AXUIElementRef
control_center_menu_extra(AXUIElementRef app)
{
    /* Status items live on the "extras" menu bar, not the app menu bar. */
    AXUIElementRef menu_bar = (AXUIElementRef)copy_attribute(app, kAXExtrasMenuBarAttribute);
    if (menu_bar == NULL) {
        return NULL;
    }
    AXUIElementRef item = find_descendant(menu_bar, MENU_EXTRA_IDENTIFIER);
    CFRelease(menu_bar);
    return item;
}

/*
 * panel_is_open — whether Control Center currently shows any window.
 *
 * Inputs:
 *   app — Control Center's application element
 *
 * Output:
 *   true if at least one window is up.
 */
static bool
panel_is_open(AXUIElementRef app)
{
    CFArrayRef windows = copy_attribute(app, kAXWindowsAttribute);
    if (windows == NULL) {
        return false;
    }
    bool open = CFArrayGetCount(windows) > 0;
    CFRelease(windows);
    return open;
}

/*
 * wait_for_panel_closed — poll until Control Center shows no window or
 * the timeout passes.
 *
 * Inputs:
 *   app     — Control Center's application element
 *   seconds — how long to wait at most
 *
 * Output:
 *   true if the panel is closed.
 */
static bool
wait_for_panel_closed(AXUIElementRef app, double seconds)
{
    for (double waited = 0; waited < seconds; waited += WAIT_POLL_SECONDS) {
        if (!panel_is_open(app)) {
            return true;
        }
        usleep((useconds_t)(WAIT_POLL_SECONDS * 1e6));
    }
    return !panel_is_open(app);
}

/*
 * close_panel — dismiss the Control Center panel with an Escape keystroke
 * delivered straight to Control Center's process. The panel does not close
 * on its own after a Focus change, and pressing its menu bar item again
 * does not close it either, so Escape is the one reliable way down.
 *
 * Inputs:
 *   app — Control Center's application element
 *   pid — Control Center's process id
 */
static void
close_panel(AXUIElementRef app, pid_t pid)
{
    const CGKeyCode escape = 53;
    for (int attempt = 0; attempt < 3 && panel_is_open(app); attempt++) {
        CGEventRef down = CGEventCreateKeyboardEvent(NULL, escape, true);
        CGEventRef up = CGEventCreateKeyboardEvent(NULL, escape, false);
        CGEventPostToPid(pid, down);
        CGEventPostToPid(pid, up);
        CFRelease(down);
        CFRelease(up);
        wait_for_panel_closed(app, 0.5);
    }
    /* Let the close animation and any Focus-triggered rebuild finish. */
    usleep(300000);
}

/*
 * open_focus_list — open the Control Center panel, enter its Focus list and
 * return the Do Not Disturb toggle.
 *
 * Right after a Focus change Control Center rebuilds its panel, and a tile
 * press that lands in that window shows nothing, so the sequence is tried
 * twice with the panel closed and a short pause in between.
 *
 * Inputs:
 *   app        — Control Center's application element
 *   menu_extra — its menu bar item
 *   pid        — its process id
 *   problem    — receives what went wrong on failure
 *
 * Output:
 *   The toggle (caller releases), or NULL.
 */
static AXUIElementRef
open_focus_list(AXUIElementRef app, AXUIElementRef menu_extra, pid_t pid, NSString **problem)
{
    for (int attempt = 0; attempt < 2; attempt++) {
        if (attempt > 0) {
            close_panel(app, pid);
            usleep(500000);
        }
        if (!panel_is_open(app) && AXUIElementPerformAction(menu_extra, kAXPressAction) != kAXErrorSuccess) {
            *problem = @"Control Center could not be opened.";
            continue;
        }
        AXUIElementRef tile = wait_for_control(app, FOCUS_TILE_IDENTIFIER);
        if (tile == NULL) {
            *problem = @"Focus did not appear in Control Center.";
            continue;
        }
        AXError pressed = AXUIElementPerformAction(tile, kAXPressAction);
        CFRelease(tile);
        if (pressed != kAXErrorSuccess) {
            *problem = @"Focus could not be opened in Control Center.";
            continue;
        }
        AXUIElementRef toggle = wait_for_control(app, DO_NOT_DISTURB_IDENTIFIER);
        if (toggle != NULL) {
            return toggle;
        }
        *problem = @"Do Not Disturb did not appear in the Focus list.";
    }
    return NULL;
}

/* focus_permitted — see focus.h. */
BOOL
focus_permitted(void)
{
    return AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)@{ (__bridge id)kAXTrustedCheckOptionPrompt : @YES });
}

/*
 * press_toggle — bring the Do Not Disturb toggle to a state, with the Focus
 * list open.
 *
 * Inputs:
 *   toggle  — the toggle
 *   on      — the state wanted
 *   changed — receives whether it was pressed
 *
 * Output:
 *   nil, or what went wrong.
 */
static NSString *
press_toggle(AXUIElementRef toggle, BOOL on, BOOL *changed)
{
    bool current = false;

    if (!toggle_value(toggle, &current)) {
        return @"The Do Not Disturb switch could not be read.";
    }
    if (current == (bool)on) {
        return nil;
    }
    if (AXUIElementPerformAction(toggle, kAXPressAction) != kAXErrorSuccess) {
        return @"The Do Not Disturb switch could not be pressed.";
    }
    *changed = YES;
    return nil;
}

/* focus_switch — see focus.h. */
NSString *
focus_switch(BOOL on, BOOL *changed)
{
    *changed = NO;
    if (!AXIsProcessTrusted()) {
        return @"The Accessibility permission has not been given.";
    }

    NSRunningApplication *control_center =
        [NSRunningApplication runningApplicationsWithBundleIdentifier:@CONTROL_CENTER_BUNDLE_ID].firstObject;

    if (control_center == nil) {
        return @"Control Center is not running.";
    }

    pid_t pid = control_center.processIdentifier;
    AXUIElementRef app = AXUIElementCreateApplication(pid);
    AXUIElementRef menu_extra = control_center_menu_extra(app);
    NSString *problem = @"Control Center was not found in the menu bar.";

    if (menu_extra != NULL) {
        AXUIElementRef toggle = open_focus_list(app, menu_extra, pid, &problem);

        if (toggle != NULL) {
            problem = press_toggle(toggle, on, changed);
            CFRelease(toggle);
        }
        close_panel(app, pid);
        CFRelease(menu_extra);
    }
    CFRelease(app);
    return problem;
}
