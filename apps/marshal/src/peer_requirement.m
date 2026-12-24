/*
 * peer_requirement.m — see peer_requirement.h.
 */
#import "peer_requirement.h"

#import <CommonCrypto/CommonDigest.h>
#import <Security/Security.h>

/*
 * own_certificate — the certificate this process was signed with.
 *
 * Output:
 *   its DER bytes; nil for an ad-hoc signature, or if it cannot be read.
 */
static NSData *
own_certificate(void)
{
    SecCodeRef code = NULL;
    SecStaticCodeRef file = NULL;
    CFDictionaryRef info = NULL;
    NSData *der = nil;

    if (SecCodeCopySelf(kSecCSDefaultFlags, &code) == errSecSuccess &&
        SecCodeCopyStaticCode(code, kSecCSDefaultFlags, &file) == errSecSuccess &&
        SecCodeCopySigningInformation(file, kSecCSSigningInformation, &info) == errSecSuccess) {
        NSArray *chain = ((__bridge NSDictionary *)info)[(__bridge NSString *)kSecCodeInfoCertificates];

        if (chain.count > 0) {
            der = CFBridgingRelease(SecCertificateCopyData((__bridge SecCertificateRef)chain.firstObject));
        }
    }
    if (info != NULL) {
        CFRelease(info);
    }
    if (file != NULL) {
        CFRelease(file);
    }
    if (code != NULL) {
        CFRelease(code);
    }
    return der;
}

/*
 * peer_requirement — see peer_requirement.h.
 */
NSString *
peer_requirement(NSString *identifier)
{
    NSData *der = own_certificate();
    unsigned char digest[CC_SHA1_DIGEST_LENGTH];
    NSMutableString *hex = [NSMutableString string];

    if (der == nil) {
        return nil;
    }
    /* SHA-1 is what the requirement language's H"..." compares. */
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    CC_SHA1(der.bytes, (CC_LONG)der.length, digest);
#pragma clang diagnostic pop
    for (size_t i = 0; i < sizeof(digest); i++) {
        [hex appendFormat:@"%02x", digest[i]];
    }
    return [NSString stringWithFormat:@"identifier \"%@\" and certificate leaf = H\"%@\"", identifier, hex];
}
