/* private_api.h — the calls macOS has no public header for. */
#pragma once

#import <Cocoa/Cocoa.h>

/*
 * CGWindowListCreateImage was obsoleted in the macOS 15 SDK headers, but the
 * symbol is still present in CoreGraphics at runtime. Load it dynamically so
 * the binary builds against any SDK. (Future: migrate to ScreenCaptureKit.)
 */
typedef CGImageRef (*gf_clci_t)(CGRect, uint32_t /*CGWindowListOption*/,
                                CGWindowID, uint32_t /*CGWindowImageOption*/);
extern gf_clci_t g_cg_window_list_create_image;

/*
 * Private SkyLight call (re-exported by CoreGraphics) that switches one of the
 * system's symbolic hotkeys on or off, the same switch System Settings >
 * Keyboard Shortcuts flips. Used to take Cmd+Tab away from the Dock; see
 * hotkeys.m. Loaded dynamically like CGWindowListCreateImage.
 */
typedef CGError (*gf_cssshke_t)(int hotkey, bool enabled);
extern gf_cssshke_t g_cgs_set_symbolic_hot_key_enabled;

/* Look the two up. Once, at launch, before anything else here is used. */
void gf_load_symbols(void);

/* Private API. Maps an AX window element to its CGWindowID. Stable for ~15 years. */
extern AXError _AXUIElementGetWindow(AXUIElementRef element, CGWindowID *out);
