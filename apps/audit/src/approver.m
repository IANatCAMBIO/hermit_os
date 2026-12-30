/*
 * approver.m — signing what the user approves.
 */
#import "approver.h"

#import "baseline.h"

#import <LocalAuthentication/LocalAuthentication.h>
#import <Security/Security.h>

#include "shared_db.h"

/*
 * The attribute that holds an enclave key's wrapped form.  It is
 * kSecAttrTokenOID in Security's own headers, not in the SDK's; CryptoKit's
 * dataRepresentation of such a key is this.
 */
static NSString *const wrapped_form = @"toid";

/*
 * approver_key_text — see approver.h.
 */
NSString *
approver_key_text(SecKeyRef key)
{
    SecKeyRef public_key = SecKeyCopyPublicKey(key);
    NSData *bytes = public_key != NULL ? CFBridgingRelease(SecKeyCopyExternalRepresentation(public_key, NULL)) : nil;
    NSMutableString *text = [NSMutableString string];

    for (NSUInteger i = 0; i < bytes.length; i++) {
        [text appendFormat:@"%02x", ((const unsigned char *)bytes.bytes)[i]];
    }
    if (public_key != NULL) {
        CFRelease(public_key);
    }
    return text.length > 0 ? text : nil;
}

/*
 * approver_verify — see approver.h.
 */
BOOL
approver_verify(NSData *text, NSData *signature, NSString *key)
{
    NSMutableData *bytes = [NSMutableData data];
    NSDictionary *kind = @{
        (id)kSecAttrKeyType : (id)kSecAttrKeyTypeECSECPrimeRandom,
        (id)kSecAttrKeyClass : (id)kSecAttrKeyClassPublic,
    };
    SecKeyRef public_key;
    BOOL good;

    for (NSUInteger i = 0; i + 1 < key.length; i += 2) {
        unsigned char byte = (unsigned char)strtoul([key substringWithRange:NSMakeRange(i, 2)].UTF8String, NULL, 16);

        [bytes appendBytes:&byte length:1];
    }
    public_key = SecKeyCreateWithData((__bridge CFDataRef)bytes, (__bridge CFDictionaryRef)kind, NULL);
    if (public_key == NULL) {
        return NO;
    }
    good = SecKeyVerifySignature(public_key, APPROVER_ALGORITHM, (__bridge CFDataRef)text,
                                 (__bridge CFDataRef)signature, NULL);
    CFRelease(public_key);
    return good;
}

/*
 * make_key — make a key in the Secure Enclave.
 *
 * Inputs:
 *   error — receives why not
 *
 * Output: its wrapped form, or nil.
 */
static NSData *
make_key(NSError **error)
{
    CFErrorRef failure = NULL;
    SecAccessControlRef access = SecAccessControlCreateWithFlags(
        NULL, kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        kSecAccessControlPrivateKeyUsage | kSecAccessControlUserPresence, &failure);
    NSDictionary *wanted;
    SecKeyRef key;
    NSData *wrapped = nil;

    if (access == NULL) {
        *error = CFBridgingRelease(failure);
        return nil;
    }
    wanted = @{
        (id)kSecAttrKeyType : (id)kSecAttrKeyTypeECSECPrimeRandom,
        (id)kSecAttrKeySizeInBits : @256,
        (id)kSecAttrTokenID : (id)kSecAttrTokenIDSecureEnclave,
        (id)kSecPrivateKeyAttrs : @{
            (id)kSecAttrIsPermanent : @NO,
            (id)kSecAttrAccessControl : (__bridge id)access,
        },
    };
    key = SecKeyCreateRandomKey((__bridge CFDictionaryRef)wanted, &failure);
    CFRelease(access);
    if (key == NULL) {
        *error = CFBridgingRelease(failure);
        return nil;
    }
    wrapped = ((NSDictionary *)CFBridgingRelease(SecKeyCopyAttributes(key)))[wrapped_form];
    CFRelease(key);
    if (wrapped == nil) {
        *error = audit_error(@"This version of macOS does not give out the key it made.");
    }
    return wrapped;
}

/*
 * open_key — a key from its wrapped form.
 *
 * Inputs:
 *   wrapped — the form
 *   context — asks for the user when the key is used
 *   error   — receives why not
 *
 * Output: the key, to release, or NULL.
 */
static SecKeyRef
open_key(NSData *wrapped, LAContext *context, NSError **error)
{
    CFErrorRef failure = NULL;
    NSDictionary *kind = @{
        (id)kSecAttrKeyType : (id)kSecAttrKeyTypeECSECPrimeRandom,
        (id)kSecAttrKeyClass : (id)kSecAttrKeyClassPrivate,
        (id)kSecAttrKeySizeInBits : @256,
        (id)kSecAttrTokenID : (id)kSecAttrTokenIDSecureEnclave,
        (id)kSecUseAuthenticationContext : context,
        wrapped_form : wrapped,
    };
    SecKeyRef key = SecKeyCreateWithData((__bridge CFDataRef)[NSData data], (__bridge CFDictionaryRef)kind, &failure);

    if (key == NULL) {
        *error = CFBridgingRelease(failure);
    }
    return key;
}

/*
 * sign_text — approver's work, which waits for the user.
 *
 * Inputs:
 *   text, trusted, reason — sign:trusted:reason:done:'s
 *   key_text              — receives the public key in hex
 *   error                 — receives why not
 *
 * Output: the signature, or nil.
 */
static NSData *
sign_text(NSData *text, NSString *trusted, NSString *reason, NSString **key_text, NSError **error)
{
    LAContext *context = [[LAContext alloc] init];
    NSString *stored = nil, *why = nil;
    CFErrorRef failure = NULL;
    NSData *wrapped, *signature;
    SecKeyRef key;

    if (!baseline_setting(SHARED_SETTING_AUDIT_KEY, &stored, &why)) {
        *error = audit_error(why);
        return nil;
    }
    wrapped = stored != nil ? [[NSData alloc] initWithBase64EncodedString:stored options:0] : nil;
    if (wrapped == nil && trusted.length == 0) {
        wrapped = make_key(error);
        if (wrapped == nil || !baseline_set_setting(SHARED_SETTING_AUDIT_KEY,
                                                    [wrapped base64EncodedStringWithOptions:0], error)) {
            return nil;
        }
    }
    context.localizedReason = reason;
    key = wrapped != nil ? open_key(wrapped, context, error) : NULL;
    *key_text = key != NULL ? approver_key_text(key) : nil;
    if (trusted.length > 0 && ![*key_text isEqualToString:trusted]) {
        if (key != NULL) {
            CFRelease(key);
        }
        *error = audit_error(@"The key in the database is not the one the helper trusts. If the database was restored "
                              "or replaced by you, run “make forget-key” in apps/audit, and establish the baseline again.");
        return nil;
    }
    if (key == NULL) {
        return nil;
    }
    signature = CFBridgingRelease(SecKeyCreateSignature(key, APPROVER_ALGORITHM, (__bridge CFDataRef)text, &failure));
    CFRelease(key);
    if (signature == nil) {
        NSError *refused = CFBridgingRelease(failure);
        BOOL cancelled = [refused.domain isEqualToString:LAErrorDomain] &&
                         (refused.code == LAErrorUserCancel || refused.code == LAErrorSystemCancel ||
                          refused.code == LAErrorAppCancel);

        *error = cancelled ? [NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil]
                           : refused;
    }
    return signature;
}

@implementation approver

/*
 * sign:trusted:reason:done: — see approver.h.
 */
- (void)
sign:(NSData *)text trusted:(NSString *)trusted reason:(NSString *)reason
done:(void (^)(NSData *signature, NSString *key, NSError *error))done
{
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *key = nil;
        NSError *error = nil;
        NSData *signature = sign_text(text, trusted, reason, &key, &error);

        dispatch_async(dispatch_get_main_queue(), ^{
            done(signature, key, error);
        });
    });
}

@end
