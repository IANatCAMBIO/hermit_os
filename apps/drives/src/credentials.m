/*
 * credentials.m — the Google client and the sign-in, in the keychain.
 */
#import "credentials.h"

#import <Security/Security.h>

#include "identity.h"

static NSString *const key_client_id = @"client_id";
static NSString *const key_client_secret = @"client_secret";
static NSString *const key_refresh_token = @"refresh_token";

/*
 * keychain_query — what finds the item.
 *
 * Output: the query, to add to.
 */
static NSMutableDictionary *
keychain_query(void)
{
    return [@{
        (__bridge id)kSecClass : (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService : @DRIVES_KEYCHAIN_SERVICE,
        (__bridge id)kSecAttrAccount : @"google",
    } mutableCopy];
}

/* The access list of a login keychain item has had no other interface since
 * macOS 10.10, when these were deprecated in favour of access groups. */
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"

/*
 * item_access — an access list with this app and its extension on it.
 *
 * Output: the list, or nil if macOS would not make it.
 */
static id
item_access(void)
{
    NSString *extension = [NSBundle.mainBundle.builtInPlugInsPath
        stringByAppendingPathComponent:@DRIVES_EXTENSION_NAME ".appex"];
    const char *const paths[] = { NULL, extension.fileSystemRepresentation };    /* NULL: this program */
    NSMutableArray *trusted = [NSMutableArray array];
    SecAccessRef access = NULL;

    for (size_t i = 0; i < sizeof(paths) / sizeof(paths[0]); i++) {
        SecTrustedApplicationRef program = NULL;

        if (SecTrustedApplicationCreateFromPath(paths[i], &program) == errSecSuccess) {
            [trusted addObject:(__bridge_transfer id)program];
        }
    }
    if (SecAccessCreate(CFSTR(DRIVES_APP_NAME), (__bridge CFArrayRef)trusted, &access) != errSecSuccess) {
        return nil;
    }
    return (__bridge_transfer id)access;
}

#pragma clang diagnostic pop

@implementation credentials

/*
 * has_client — see credentials.h.
 */
- (BOOL)
has_client
{
    return self.client_id.length > 0 && self.client_secret.length > 0;
}

/*
 * load — see credentials.h.
 */
+ (credentials *)
load
{
    credentials *found = [[credentials alloc] init];
    NSMutableDictionary *query = keychain_query();
    CFTypeRef data = NULL;
    NSDictionary *values;

    query[(__bridge id)kSecReturnData] = @YES;
    if (SecItemCopyMatching((__bridge CFDictionaryRef)query, &data) != errSecSuccess) {
        return found;
    }
    values = [NSJSONSerialization JSONObjectWithData:(__bridge_transfer NSData *)data options:0 error:NULL];
    if ([values isKindOfClass:NSDictionary.class]) {
        found.client_id = values[key_client_id];
        found.client_secret = values[key_client_secret];
        found.refresh_token = values[key_refresh_token];
    }
    return found;
}

/*
 * save: — see credentials.h.  Deleted and added, not updated: the new item
 * gets an access list for the programs as they are signed now.
 */
- (BOOL)
save:(NSError **)error
{
    NSMutableDictionary *values = [NSMutableDictionary dictionary], *item = keychain_query();
    OSStatus status;

    values[key_client_id] = self.client_id;
    values[key_client_secret] = self.client_secret;
    values[key_refresh_token] = self.refresh_token;
    SecItemDelete((__bridge CFDictionaryRef)item);
    item[(__bridge id)kSecAttrLabel] = @DRIVES_APP_NAME ": Google sign-in";
    item[(__bridge id)kSecAttrAccess] = item_access();
    item[(__bridge id)kSecValueData] = [NSJSONSerialization dataWithJSONObject:values options:0 error:NULL];
    status = SecItemAdd((__bridge CFDictionaryRef)item, NULL);
    if (status != errSecSuccess && error != NULL) {
        NSString *why = (__bridge_transfer NSString *)SecCopyErrorMessageString(status, NULL);

        *error = [NSError errorWithDomain:NSOSStatusErrorDomain code:status
                                 userInfo:@{ NSLocalizedDescriptionKey : why ?: @"The keychain refused it." }];
    }
    return status == errSecSuccess;
}

/*
 * read_client_file: — see credentials.h.
 */
- (BOOL)
read_client_file:(NSData *)data
{
    NSDictionary *file = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    NSDictionary *client = [file isKindOfClass:NSDictionary.class] ? file[@"installed"] : nil;

    if (![client isKindOfClass:NSDictionary.class] || ![client[key_client_id] isKindOfClass:NSString.class] ||
        ![client[key_client_secret] isKindOfClass:NSString.class]) {
        return NO;
    }
    self.client_id = client[key_client_id];
    self.client_secret = client[key_client_secret];
    return YES;
}

@end
