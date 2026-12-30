/*
 * approver.h — signing what the user approves, with a key that never leaves
 * the Secure Enclave and that it uses only once Touch ID or the login
 * password says the user is there.
 *
 * The Keychain keeps such keys only for apps with an Apple provisioning
 * profile.  The key's wrapped form is kept in the shared database instead
 * (SHARED_SETTING_AUDIT_KEY): no other Mac's enclave can use it, and this
 * one's asks for the user each time.
 */
#import <Foundation/Foundation.h>

@interface approver : NSObject

/*
 * sign:trusted:reason:done: — sign a text, having the user confirm it.  The
 * first time, a key is made.
 *
 * Inputs:
 *   text    — the text
 *   trusted — the public key the helper trusts, in hex; empty for none yet
 *   reason  — completes "Audit is trying to …"
 *   done    — called on the main thread with the signature and the public
 *             key in hex, or an error; its code is NSUserCancelledError when
 *             the user said no
 */
- (void)sign:(NSData *)text trusted:(NSString *)trusted reason:(NSString *)reason
        done:(void (^)(NSData *signature, NSString *key, NSError *error))done;

@end

/*
 * approver_verify — whether a text was signed with a key.
 *
 * Inputs:
 *   text      — the text
 *   signature — its signature
 *   key       — the public key, in hex
 *
 * Output: YES if so.
 */
BOOL approver_verify(NSData *text, NSData *signature, NSString *key);

/*
 * approver_key_text — a key's public half in hex.
 *
 * Inputs:
 *   key — the private key
 *
 * Output: the text, or nil.
 */
NSString *approver_key_text(SecKeyRef key);

/* How texts are signed. */
#define APPROVER_ALGORITHM kSecKeyAlgorithmECDSASignatureMessageX962SHA256
