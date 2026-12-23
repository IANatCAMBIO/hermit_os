/* private_api.m — the calls macOS has no public header for. */

#import <Cocoa/Cocoa.h>

#import "private_api.h"

#include <dlfcn.h>

gf_clci_t g_cg_window_list_create_image = NULL;

gf_cssshke_t g_cgs_set_symbolic_hot_key_enabled = NULL;

void
gf_load_symbols(void)
{
    if (!g_cg_window_list_create_image) {
        g_cg_window_list_create_image = (gf_clci_t)dlsym(RTLD_DEFAULT, "CGWindowListCreateImage");
    }
    if (!g_cgs_set_symbolic_hot_key_enabled) {
        g_cgs_set_symbolic_hot_key_enabled =
            (gf_cssshke_t)dlsym(RTLD_DEFAULT, "CGSSetSymbolicHotKeyEnabled");
    }
}
