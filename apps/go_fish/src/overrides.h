// overrides.h — names and icons the user gives windows.
#pragma once

#import <Cocoa/Cocoa.h>

@class GFEntry;

// Read the override rules from the user defaults again.
void gf_reloadOverrideRules(void);

// Give an entry the name and icon of the first rule that matches it.
void gf_applyOverride(GFEntry *ge);
