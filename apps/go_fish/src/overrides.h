/* overrides.h — names and icons the user gives windows. */
#pragma once

#import <Cocoa/Cocoa.h>

@class gf_entry;

/* Read the override rules from the user defaults again. */
void gf_reload_override_rules(void);

/* Give an entry the name and icon of the first rule that matches it. */
void gf_apply_override(gf_entry *ge);
