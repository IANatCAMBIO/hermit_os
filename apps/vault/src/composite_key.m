/*
 * composite_key — see composite_key.h.
 */

#import "composite_key.h"

/*
 * composite_key_create — see composite_key.h.
 */
KPKCompositeKey *
composite_key_create(NSString *password, NSURL *key_file_url, NSError **error)
{
    KPKCompositeKey *key = [[KPKCompositeKey alloc] init];

    if (password != nil) {
        [key addKey:[KPKKey keyWithPassword:password]];
    }
    if (key_file_url != nil) {
        NSData *data = [NSData dataWithContentsOfURL:key_file_url options:0 error:error];
        if (data == nil) {
            return nil;
        }
        [key addKey:[KPKKey keyWithKeyFileData:data]];
    }
    return key;
}
