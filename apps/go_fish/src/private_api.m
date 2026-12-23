// private_api.m — the calls macOS has no public header for.

#import <Cocoa/Cocoa.h>

#import "private_api.h"

#include <dlfcn.h>

gf_clci_t gCGWindowListCreateImage = NULL;

gf_cssshke_t gCGSSetSymbolicHotKeyEnabled = NULL;

void gf_loadSymbols(void) {
    if (!gCGWindowListCreateImage) {
        gCGWindowListCreateImage = (gf_clci_t)dlsym(RTLD_DEFAULT, "CGWindowListCreateImage");
    }
    if (!gCGSSetSymbolicHotKeyEnabled) {
        gCGSSetSymbolicHotKeyEnabled =
            (gf_cssshke_t)dlsym(RTLD_DEFAULT, "CGSSetSymbolicHotKeyEnabled");
    }
}
