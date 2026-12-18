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
