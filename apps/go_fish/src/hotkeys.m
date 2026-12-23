/* hotkeys.m — Cmd+Tab, Cmd+` and Escape. */

#import <Cocoa/Cocoa.h>
#import <Carbon/Carbon.h>   /* RegisterEventHotKey */

#import "hotkeys.h"
#import "panel.h"
#import "prefs.h"
#import "private_api.h"
#import "switcher.h"
#import "shared_ui.h"

/*
 * Set to 1 when the hotkey modifier is released before the panel has opened
 * (i.e. g_active is still 0 when the release poll sees it). gf_show_panel skips
 * the grid and lets gf_on_commit activate the window silently.
 */
atomic_int g_quick_switch = 0;

/*
 * Uptime, in nanoseconds, of the most recent hotkey press. A modifier release
 * only counts as a quick switch if it lands inside the quick-switch delay
 * window opened by that press, and gf_show_delay_ms charges the time since the
 * press against that delay.
 */
atomic_ullong g_hotkey_press_ns = 0;

/*
 * Monotonic nanoseconds; unaffected by wall-clock changes, and does not
 * advance while the machine is asleep.
 */
uint64_t
gf_now_ns(void)
{
    return clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
}

/*
 * =========================================================================
 * Hotkeys — Cmd+Tab / Cmd+` via RegisterEventHotKey
 * =========================================================================
 *
 * The switch shortcuts are Carbon hotkeys. The WindowServer matches them
 * itself, so unlike a CGEventTap they keep firing while another app holds
 * Secure Event Input (Terminal at a sudo prompt, password fields).
 *
 * A hotkey only reports its key press, so the rest of the gesture is covered
 * separately:
 *   - the modifier release is polled from the HID modifier state while a
 *     hotkey-started activation is open (gf_on_switch_hotkey);
 *   - Escape and modifier+Escape are registered while the grid is on screen
 *     (gf_set_escape_hotkeys, from gf_show_panel / gf_hide_panel).
 *
 * The system's own shortcuts on these keys win over registered hotkeys:
 * Cmd+Tab and Cmd+Shift+Tab (the Dock's switcher) and Cmd+` (move focus to
 * the next window). With the Cmd modifier go_fish switches them off while it
 * runs and puts back the user's saved setting when it exits.
 */

#define GF_COUNT(array) (sizeof(array) / sizeof((array)[0]))

/*
 * The hotkey modifier in both forms go_fish needs it: an event-flag mask for
 * the release poll and a Carbon modifier for RegisterEventHotKey. Indexed by
 * g_hotkey_modifier. Option is not offered: macOS 15 and later refuse hotkeys
 * whose only modifier is Option.
 */
typedef struct {
    CGEventFlags flag;
    UInt32       carbon;
} gf_modifier_t;

static const gf_modifier_t gf_hotkey_modifiers[] = {
    { kCGEventFlagMaskCommand, cmdKey     },  /* 0 = Cmd+Tab (default) */
    { kCGEventFlagMaskControl, controlKey },  /* 1 = Ctrl+Tab */
};

/* Signature shared by every go_fish hotkey ('gfsh'). */
static const OSType gf_hotkey_signature = 'gfsh';

enum gf_hotkey_id {
    gf_hotkey_next = 1,       /* modifier+Tab */
    gf_hotkey_prev,           /* modifier+Shift+Tab */
    gf_hotkey_app_next,       /* modifier+` */
    gf_hotkey_app_prev,       /* modifier+Shift+` */
    gf_hotkey_escape,         /* Escape, while the grid is up */
    gf_hotkey_modifier_escape /* modifier+Escape, while the grid is up */
};

/* The always-registered hotkeys and the gf_on_hotkey arguments each stands for. */
typedef struct {
    UInt32 id;
    UInt32 key_code;
    int    shift;
    int    scope;
} gf_switch_hotkey_t;

static const gf_switch_hotkey_t gf_switch_hotkeys[] = {
    { gf_hotkey_next,     kVK_Tab,        0, 0 },
    { gf_hotkey_prev,     kVK_Tab,        1, 0 },
    { gf_hotkey_app_next, kVK_ANSI_Grave, 0, 1 },
    { gf_hotkey_app_prev, kVK_ANSI_Grave, 1, 1 },
};

/*
 * System symbolic hotkeys on the Cmd versions of the switch shortcuts:
 * Cmd+Tab, Cmd+Shift+Tab, and Cmd+` (move focus to next window).
 */
static const int gf_symbolic_hotkeys[] = { 1, 2, 27 };

static EventHotKeyRef    gf_switch_refs[GF_COUNT(gf_switch_hotkeys)];
static EventHotKeyRef    gf_escape_refs[2];      /* non-NULL while the grid is up */
static dispatch_source_t gf_release_poll = nil;  /* non-nil during an activation */

/* Release poll interval. Far inside the 75 ms shortest quick-switch delay. */
static const uint64_t gf_release_poll_ns = 10 * NSEC_PER_MSEC;

/*
 * gf_hotkey_modifier_index — the configured hotkey modifier as an index.
 *
 * Inputs:
 *   none (reads g_hotkey_modifier)
 *
 * Output:
 *   an index into gf_hotkey_modifiers. An out-of-range stored value (such as
 *   the retired Option+Tab setting) means Cmd, the default.
 */
int
gf_hotkey_modifier_index(void)
{
    int choice = atomic_load(&g_hotkey_modifier);
    if (choice < 0 || choice >= (int)GF_COUNT(gf_hotkey_modifiers)) {
        return 0;
    }
    return choice;
}

/*
 * gf_hotkey_modifier — the configured hotkey modifier.
 *
 * Inputs:  none (reads g_hotkey_modifier)
 * Output:  the gf_hotkey_modifiers entry at gf_hotkey_modifier_index().
 */
static const gf_modifier_t *
gf_hotkey_modifier(void)
{
    return &gf_hotkey_modifiers[gf_hotkey_modifier_index()];
}

/*
 * gf_register_hotkey — register one go_fish hotkey on the application target.
 *
 * Inputs:
 *   id        — gf_hotkey_id to report when it fires
 *   key_code  — virtual key code (kVK_*)
 *   modifiers — Carbon modifier mask (cmdKey, shiftKey, ...)
 *
 * Output:
 *   the hotkey ref, or NULL if macOS refused it (logged).
 */
static EventHotKeyRef
gf_register_hotkey(UInt32 id, UInt32 key_code, UInt32 modifiers)
{
    EventHotKeyID hotkey_id = { gf_hotkey_signature, id };
    EventHotKeyRef ref = NULL;
    OSStatus status = RegisterEventHotKey(key_code, modifiers, hotkey_id,
                                          GetApplicationEventTarget(), 0, &ref);
    if (status != noErr) {
        fprintf(stderr, "go_fish: could not register hotkey %u (error %d); "
                "that shortcut will not work.\n", (unsigned)id, (int)status);
        return NULL;
    }
    return ref;
}

/*
 * gf_unregister_hotkey — unregister a hotkey and clear its ref.
 *
 * Inputs:
 *   ref — address of the ref to release; *ref may be NULL
 *
 * Output:
 *   none; *ref is NULL afterwards
 */
static void
gf_unregister_hotkey(EventHotKeyRef *ref)
{
    if (*ref) {
        UnregisterEventHotKey(*ref);
        *ref = NULL;
    }
}

/*
 * gf_set_escape_hotkeys — register or drop the Escape hotkeys that cancel the
 * grid: plain Escape (grid opened from the menu) and modifier+Escape (grid
 * opened by the hotkey, modifier still held). Main thread only.
 *
 * Inputs:
 *   on — true while the grid is on screen
 *
 * Output:
 *   none. Repeated calls with the same value are no-ops.
 */
void
gf_set_escape_hotkeys(bool on)
{
    if (!on) {
        gf_unregister_hotkey(&gf_escape_refs[0]);
        gf_unregister_hotkey(&gf_escape_refs[1]);
        return;
    }
    if (gf_escape_refs[0]) {
        return;
    }
    gf_escape_refs[0] = gf_register_hotkey(gf_hotkey_escape, kVK_Escape, 0);
    gf_escape_refs[1] = gf_register_hotkey(gf_hotkey_modifier_escape, kVK_Escape,
                                           gf_hotkey_modifier()->carbon);
}

/*
 * gf_saved_symbolic_enabled — the user's saved setting for a system symbolic
 * hotkey, from System Settings > Keyboard Shortcuts.
 *
 * Read from com.apple.symbolichotkeys rather than from the live WindowServer
 * state, so a go_fish that crashed with the shortcuts switched off doesn't
 * mistake that for the user's choice on the next run.
 *
 * Inputs:
 *   hotkey — symbolic hotkey id
 *
 * Output:
 *   the saved "enabled" flag; true when none is saved (the macOS default).
 */
static bool
gf_saved_symbolic_enabled(int hotkey)
{
    NSDictionary *all = [[NSUserDefaults standardUserDefaults]
        persistentDomainForName:@"com.apple.symbolichotkeys"][@"AppleSymbolicHotKeys"];
    if (![all isKindOfClass:[NSDictionary class]]) {
        return true;
    }
    NSDictionary *entry = all[[@(hotkey) stringValue]];
    if (![entry isKindOfClass:[NSDictionary class]] || !entry[@"enabled"]) {
        return true;
    }
    return [entry[@"enabled"] boolValue];
}

/*
 * gf_take_system_shortcuts — switch the system's Cmd+Tab, Cmd+Shift+Tab and
 * Cmd+` off so go_fish's hotkeys get them, or put back the user's saved
 * setting for each.
 *
 * Inputs:
 *   take — true to switch them off, false to restore the saved settings
 *
 * Output:
 *   none. A no-op if the private symbol is missing.
 */
static void
gf_take_system_shortcuts(bool take)
{
    if (!g_cgs_set_symbolic_hot_key_enabled) {
        return;
    }
    for (size_t i = 0; i < GF_COUNT(gf_symbolic_hotkeys); i++) {
        int hotkey = gf_symbolic_hotkeys[i];
        g_cgs_set_symbolic_hot_key_enabled(hotkey, take ? false : gf_saved_symbolic_enabled(hotkey));
    }
}

/*
 * gf_restore_system_shortcuts — atexit handler: put back the user's saved
 * system shortcuts.
 *
 * Inputs:  none
 * Output:  none
 */
static void
gf_restore_system_shortcuts(void)
{
    gf_take_system_shortcuts(false);
}

/*
 * gf_stop_release_poll — stop watching for the modifier release.
 *
 * Inputs:  none
 * Output:  none. Safe to call when no poll is running.
 */
static void
gf_stop_release_poll(void)
{
    if (gf_release_poll) {
        dispatch_source_cancel(gf_release_poll);
        gf_release_poll = nil;
    }
}

/*
 * gf_on_modifier_released — commit the activation when the hotkey modifier
 * is released.
 *
 * A release that lands before the panel has opened (g_active still 0) and
 * inside the press's quick-switch delay is a quick switch: gf_show_panel skips
 * the grid and gf_on_commit activates the window without showing it.
 *
 * Inputs:  none
 * Output:  none
 */
static void
gf_on_modifier_released(void)
{
    uint64_t pressed = atomic_load(&g_hotkey_press_ns);
    uint64_t window  = (uint64_t)atomic_load(&g_quick_switch_delay_ms) * NSEC_PER_MSEC;
    if (!atomic_load(&g_active) && pressed && gf_now_ns() - pressed <= window) {
        atomic_store(&g_quick_switch, 1);
    }
    gf_on_commit();
}

/*
 * gf_on_switch_hotkey — start or advance an activation from a switch hotkey,
 * and watch for the modifier release that commits it. Main thread.
 *
 * Opens a fresh quick-switch window before handing the press to the
 * switcher. Repeat presses during an activation keep the running poll.
 *
 * Inputs:
 *   shift — nonzero reverses the cycle direction
 *   scope — 0 = all apps (Tab), 1 = frontmost app only (`)
 *
 * Output:
 *   none
 */
static void
gf_on_switch_hotkey(int shift, int scope)
{
    atomic_store(&g_quick_switch, 0);
    atomic_store(&g_hotkey_press_ns, gf_now_ns());
    gf_on_hotkey(shift, scope);
    if (gf_release_poll) {
        return;
    }

    CGEventFlags flag = gf_hotkey_modifier()->flag;
    gf_release_poll = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0,
                                             dispatch_get_main_queue());
    dispatch_source_set_timer(gf_release_poll, DISPATCH_TIME_NOW,
                              gf_release_poll_ns, gf_release_poll_ns / 10);
    dispatch_source_set_event_handler(gf_release_poll, ^{
        if (CGEventSourceFlagsState(kCGEventSourceStateHIDSystemState) & flag) {
            return;
        }
        gf_stop_release_poll();
        gf_on_modifier_released();
    });
    dispatch_resume(gf_release_poll);
}

/*
 * gf_hotkey_event — Carbon handler for every go_fish hotkey. Main thread.
 *
 * Inputs:
 *   event — the kEventHotKeyPressed event; call and info are unused
 *
 * Output:
 *   noErr when the hotkey is ours, eventNotHandledErr otherwise.
 */
static OSStatus
gf_hotkey_event(EventHandlerCallRef call, EventRef event, void *info)
{
    EventHotKeyID hotkey_id;
    if (GetEventParameter(event, kEventParamDirectObject, typeEventHotKeyID, NULL,
                          sizeof(hotkey_id), NULL, &hotkey_id) != noErr ||
        hotkey_id.signature != gf_hotkey_signature) {
        return eventNotHandledErr;
    }
    if (hotkey_id.id == gf_hotkey_escape || hotkey_id.id == gf_hotkey_modifier_escape) {
        gf_on_cancel();
        return noErr;
    }
    for (size_t i = 0; i < GF_COUNT(gf_switch_hotkeys); i++) {
        if (gf_switch_hotkeys[i].id == hotkey_id.id) {
            gf_on_switch_hotkey(gf_switch_hotkeys[i].shift, gf_switch_hotkeys[i].scope);
            return noErr;
        }
    }
    return eventNotHandledErr;
}

/*
 * gf_register_switch_hotkeys — (re)register the switch hotkeys for the
 * current hotkey modifier. With Cmd, take the system shortcuts only if every
 * switch hotkey registered, so a refused hotkey leaves the system's in place.
 * Called at launch and whenever the hotkey modifier setting changes.
 *
 * Inputs:  none (reads g_hotkey_modifier)
 * Output:  none
 */
void
gf_register_switch_hotkeys(void)
{
    gf_stop_release_poll();
    const gf_modifier_t *modifier = gf_hotkey_modifier();
    bool all_registered = true;
    for (size_t i = 0; i < GF_COUNT(gf_switch_hotkeys); i++) {
        const gf_switch_hotkey_t *h = &gf_switch_hotkeys[i];
        gf_unregister_hotkey(&gf_switch_refs[i]);
        gf_switch_refs[i] = gf_register_hotkey(
            h->id, h->key_code, modifier->carbon | (h->shift ? shiftKey : 0));
        all_registered = all_registered && gf_switch_refs[i];
    }
    gf_take_system_shortcuts(modifier == &gf_hotkey_modifiers[0] && all_registered);
}

/*
 * gf_install_hotkeys — install the Carbon hotkey handler, register the
 * switch hotkeys, and put the system shortcuts back when go_fish exits: on a
 * normal quit (atexit) and on SIGTERM, SIGINT or SIGHUP, which are turned
 * into a normal exit. After a crash or SIGKILL they stay off until go_fish
 * runs and exits again.
 *
 * Inputs:  none
 * Output:  none
 */
void
gf_install_hotkeys(void)
{
    EventTypeSpec pressed = { kEventClassKeyboard, kEventHotKeyPressed };
    InstallApplicationEventHandler(gf_hotkey_event, 1, &pressed, NULL, NULL);
    gf_register_switch_hotkeys();

    atexit(gf_restore_system_shortcuts);
    shared_ui_quit_on_signals(^{ exit(0); });
}
