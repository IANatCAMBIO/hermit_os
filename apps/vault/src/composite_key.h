/*
 * composite_key — the key that locks a database, made from what the user
 * gave: a password, a key file, or both.
 */

#import <Foundation/Foundation.h>
#import "KeePassKit/KeePassKit.h"

/*
 * composite_key_create — build a database's key. A part the user did not
 * give is left out: KPKCompositeKey refuses a nil key with an assertion.
 *
 * Inputs:
 *   password     — the password; nil for none (an empty one is a password)
 *   key_file_url — the key file; nil for none
 *   error        — set when the key file cannot be read; may be NULL
 *
 * Output: the key, or nil when a key file was given and cannot be read, so
 * a database is never locked, or tried, without a part the user chose.
 */
KPKCompositeKey *composite_key_create(NSString *password, NSURL *key_file_url, NSError **error);
