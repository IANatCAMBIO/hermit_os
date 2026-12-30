/*
 * setup.m — whether everything Audit needs is in place.
 */
#import "setup.h"

#import "app_prefs.h"
#import "shared_login_item.h"

#import <LocalAuthentication/LocalAuthentication.h>
#import <Security/Security.h>

#include <CommonCrypto/CommonDigest.h>
#include <sys/stat.h>

#include "identity.h"
#include "shared_db.h"
#include "watch_events.h"

/* The key in Info.plist with the code hash of the helper built along with
 * the app; the Makefile writes it. */
static NSString *const helper_hash_key = @"AuditHelperHash";

@implementation setup_facts
@end

@implementation setup_step

/*
 * step — a step of the checklist.
 *
 * Inputs:
 *   title  — what has to be in place
 *   state  — whether it is
 *   detail — how it is, and what to do
 *   action — what its button does
 *
 * Output: the step.
 */
static setup_step *
step(NSString *title, setup_state state, NSString *detail, setup_action action)
{
    setup_step *made = [[setup_step alloc] init];

    made->_title = title;
    made->_state = state;
    made->_detail = detail;
    made->_action = action;
    return made;
}

/*
 * command_step — a step that is done in Terminal.
 *
 * Inputs:
 *   title, detail — step's
 *   command       — the command, to run in apps/audit
 *
 * Output: the step.
 */
static setup_step *
command_step(NSString *title, NSString *detail, NSString *command)
{
    setup_step *made = step(title, setup_needed,
                            [NSString stringWithFormat:@"%@ Run “%@” in apps/audit.", detail, command],
                            setup_action_copy);

    made->_command = command;
    return made;
}

@end

/* ── How things are ─────────────────────────────────────────────────────── */

/*
 * signing_of — a program's signature, if it is intact.
 *
 * Inputs:
 *   where       — the program or bundle
 *   requirement — what the signature has to be, or NULL
 *
 * Output: Security's signing information, or nil.
 */
static NSDictionary *
signing_of(NSURL *where, SecRequirementRef requirement)
{
    SecStaticCodeRef code = NULL;
    CFDictionaryRef signing = NULL;

    if (SecStaticCodeCreateWithPath((__bridge CFURLRef)where, kSecCSDefaultFlags, &code) != errSecSuccess) {
        return nil;
    }
    if (SecStaticCodeCheckValidity(code, kSecCSNoNetworkAccess, requirement) == errSecSuccess) {
        SecCodeCopySigningInformation(code, kSecCSSigningInformation, &signing);
    }
    CFRelease(code);
    return CFBridgingRelease(signing);
}

/*
 * look_at_certificate — find out about the certificate the app is signed with.
 *
 * Inputs:
 *   app   — the app's bundle
 *   facts — receives it
 *
 * Output: the certificate's SHA-1 in hex, as a requirement wants it, or nil.
 */
static NSString *
look_at_certificate(NSURL *app, setup_facts *facts)
{
    NSArray *chain = signing_of(app, NULL)[(id)kSecCodeInfoCertificates];
    SecCertificateRef leaf = (__bridge SecCertificateRef)chain.firstObject;
    NSArray *wanted = @[ (id)kSecOIDX509V1ValidityNotAfter ];
    NSDictionary *values;
    SecPolicyRef policy;
    SecTrustRef trust = NULL;
    NSNumber *ends;
    NSData *bytes;
    NSMutableString *hash;
    unsigned char digest[20];

    if (leaf == NULL) {
        return nil;
    }
    facts.certificate_name = CFBridgingRelease(SecCertificateCopySubjectSummary(leaf));
    values = CFBridgingRelease(SecCertificateCopyValues(leaf, (__bridge CFArrayRef)wanted, NULL));
    ends = values[(id)kSecOIDX509V1ValidityNotAfter][(id)kSecPropertyKeyValue];
    facts.certificate_ends = ends != nil ? [NSDate dateWithTimeIntervalSinceReferenceDate:ends.doubleValue] : nil;

    policy = SecPolicyCreateWithProperties(kSecPolicyAppleCodeSigning, NULL);
    if (facts.certificate_ends != nil && facts.certificate_ends.timeIntervalSinceNow < 0) {
        facts.certificate = certificate_expired;
    } else if (SecTrustCreateWithCertificates((__bridge CFArrayRef)chain, policy, &trust) == errSecSuccess &&
               SecTrustSetNetworkFetchAllowed(trust, false) == errSecSuccess && SecTrustEvaluateWithError(trust, NULL)) {
        facts.certificate = certificate_good;
    } else {
        facts.certificate = certificate_untrusted;
    }
    if (trust != NULL) {
        CFRelease(trust);
    }
    CFRelease(policy);

    bytes = CFBridgingRelease(SecCertificateCopyData(leaf));
    CC_SHA1(bytes.bytes, (CC_LONG)bytes.length, digest);
    hash = [NSMutableString string];
    for (size_t i = 0; i < sizeof digest; i++) {
        [hash appendFormat:@"%02x", digest[i]];
    }
    return hash;
}

/*
 * only_roots — whether only root can change a file.
 *
 * Inputs:
 *   info — the file's
 *
 * Output: true if so.
 */
static bool
only_roots(const struct stat *info)
{
    return S_ISREG(info->st_mode) && info->st_uid == 0 && (info->st_mode & (S_IWGRP | S_IWOTH)) == 0;
}

/*
 * look_at_helper — find out about the helper's files.
 *
 * Inputs:
 *   app         — the app's bundle
 *   certificate — the SHA-1 of the app's certificate, or nil
 *
 * Output: how they are.
 */
static setup_helper
look_at_helper(NSURL *app, NSString *certificate)
{
    NSString *built = [NSBundle bundleWithURL:app].infoDictionary[helper_hash_key];
    NSString *text = [NSString stringWithFormat:@"identifier \"%s\" and certificate leaf = H\"%@\"", AUDIT_HELPER_ID,
                                                certificate];
    NSMutableString *installed = [NSMutableString string];
    SecRequirementRef same_signer = NULL;
    NSDictionary *signing;
    struct stat program, job;
    NSData *hash;

    if (lstat(AUDIT_HELPER_PATH, &program) != 0 || lstat(AUDIT_HELPER_JOB, &job) != 0) {
        return helper_missing;
    }
    if (!only_roots(&program) || !only_roots(&job)) {
        return helper_exposed;
    }
    if (certificate == nil || SecRequirementCreateWithString((__bridge CFStringRef)text, kSecCSDefaultFlags,
                                                             &same_signer) != errSecSuccess) {
        return helper_other_signer;
    }
    signing = signing_of([NSURL fileURLWithPath:@AUDIT_HELPER_PATH], same_signer);
    CFRelease(same_signer);
    if (signing == nil) {
        return helper_other_signer;
    }
    hash = signing[(id)kSecCodeInfoUnique];
    for (NSUInteger i = 0; i < hash.length; i++) {
        [installed appendFormat:@"%02x", ((const unsigned char *)hash.bytes)[i]];
    }
    return [installed isEqualToString:built] ? helper_good : helper_other_build;
}

/*
 * setup_look — see setup.h.
 */
void
setup_look(NSURL *app, monitor *watcher, void (^done)(setup_facts *facts))
{
    setup_facts *facts = [[setup_facts alloc] init];

    facts.state = watcher.state;
    facts.watching = watcher.watching;
    facts.approved_at = watcher.approved_at;
    facts.notices_wanted = app_prefs_notify();
    /* Signatures and the database are read from the disk. */
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *value = nil, *why = nil;
        NSError *error = nil;

        facts.helper = look_at_helper(app, look_at_certificate(app, facts));
        if (!baseline_setting(SHARED_SETTING_AUDIT_BASELINE, &value, &why)) {
            facts.database_problem = why ?: @"It cannot be read.";
        }
        if (![[[LAContext alloc] init] canEvaluatePolicy:LAPolicyDeviceOwnerAuthentication error:&error]) {
            facts.confirm_problem = error.localizedDescription ?: @"macOS cannot ask for either.";
        }
        facts.at_login = shared_login_item_state() == NSControlStateValueOn;
        shared_notice_look(^(shared_notice_permission permission) {
            facts.notices = permission;
            done(facts);
        });
    });
}

/* ── What that means ────────────────────────────────────────────────────── */

/*
 * day_text — a date without its time.
 *
 * Inputs:
 *   date — the date
 *
 * Output: the text.
 */
static NSString *
day_text(NSDate *date)
{
    return [NSDateFormatter localizedStringFromDate:date dateStyle:NSDateFormatterMediumStyle
                                          timeStyle:NSDateFormatterNoStyle];
}

/*
 * certificate_step — the certificate.
 *
 * Inputs:
 *   facts — how things are
 *
 * Output: the step.
 */
static setup_step *
certificate_step(setup_facts *facts)
{
    NSString *title = @"Signing certificate";

    switch (facts.certificate) {
    case certificate_none:
        return command_step(title, @"Audit is not signed with one, so macOS would forget its permissions with every "
                                    "build.", @"make cert && make install");
    case certificate_expired:
        return step(title, setup_needed,
                    [NSString stringWithFormat:@"“%@” expired on %@. Delete it in Keychain Access, then run “make cert”, "
                                                "“make install” and “make install-helper” in apps/audit.",
                                               facts.certificate_name, day_text(facts.certificate_ends)],
                    setup_action_keychain);
    case certificate_untrusted:
        return step(title, setup_needed,
                    [NSString stringWithFormat:@"“%@” is not trusted. Open it in Keychain Access, and under Trust set "
                                                "Code Signing to Always Trust.", facts.certificate_name],
                    setup_action_keychain);
    case certificate_good:
        return step(title, setup_done,
                    [NSString stringWithFormat:@"“%@” is trusted for code signing%@.", facts.certificate_name,
                                               facts.certificate_ends != nil
                                                   ? [@", until " stringByAppendingString:day_text(facts.certificate_ends)]
                                                   : @""],
                    setup_action_none);
    }
}

/*
 * helper_step — the helper's files.
 *
 * Inputs:
 *   facts — how things are
 *
 * Output: the step.
 */
static setup_step *
helper_step(setup_facts *facts)
{
    NSString *title = @"Helper installed", *command = @"make install-helper";

    switch (facts.helper) {
    case helper_missing:
        return command_step(title, @"It is not there.", command);
    case helper_exposed:
        return command_step(title, @"Others than root can change it, and so become root.", command);
    case helper_other_signer:
        return command_step(title, @"It is not signed with the certificate Audit is signed with, or was altered.",
                            command);
    case helper_other_build:
        return command_step(title, @"It is from another build than this app.", command);
    case helper_good:
        return step(title, setup_done, @"It matches this app, and only root can change it.", setup_action_none);
    }
}

/*
 * running_step — whether the helper runs.
 *
 * Inputs:
 *   facts — how things are
 *
 * Output: the step.
 */
static setup_step *
running_step(setup_facts *facts)
{
    NSString *title = @"Helper running";

    if (facts.state != monitor_no_helper) {
        return step(title, setup_done, @"Audit is connected to it.", setup_action_none);
    }
    if (facts.helper == helper_missing) {
        return step(title, setup_waiting, @"It has to be installed first.", setup_action_none);
    }
    return command_step(title, @"Audit cannot reach it. macOS does not start it while System Integrity Protection is "
                                "on.", @"make install-helper");
}

/*
 * access_step — whether the helper is told of events.
 *
 * Inputs:
 *   facts — how things are
 *
 * Output: the step.
 */
static setup_step *
access_step(setup_facts *facts)
{
    NSString *title = @"Full Disk Access for the helper";

    if (facts.state == monitor_no_helper || facts.watching == nil) {
        return step(title, setup_waiting, @"The helper has to run first.", setup_action_none);
    }
    if ([facts.watching isEqualToString:@WATCH_ON]) {
        return step(title, setup_done, @"It is told of changes and injections as they happen.", setup_action_none);
    }
    if ([facts.watching isEqualToString:@WATCH_NOT_PERMITTED]) {
        return step(title, setup_needed,
                    @"Click +, press ⇧⌘G and enter " @AUDIT_HELPER_PATH @". If it is listed already, remove it first. "
                     "Until then files are only compared once an hour.", setup_action_access);
    }
    if ([facts.watching isEqualToString:@WATCH_NOT_ENTITLED]) {
        return step(title, setup_needed,
                    @"macOS refuses the helper’s signature. It accepts it only with System Integrity Protection off.",
                    setup_action_none);
    }
    return command_step(title, @"macOS’s Endpoint Security did not start.", @"make install-helper");
}

/*
 * approved_step — whether there is an approved state.
 *
 * Inputs:
 *   facts — how things are
 *
 * Output: the step.
 */
static setup_step *
approved_step(setup_facts *facts)
{
    NSString *title = @"System Baseline established";

    switch (facts.state) {
    case monitor_no_helper:
    case monitor_checking:
    case monitor_no_database:
        return step(title, setup_waiting, @"The helper and the database are needed first.", setup_action_none);
    case monitor_unapproved:
        return step(title, setup_needed, @"Nothing is compared yet. Look through the list in Audit’s window, then click Establish Baseline there.",
                    setup_action_review);
    case monitor_forged:
        return step(title, setup_needed, @"The baseline was altered or removed. Look through the list in Audit’s "
                                          "window, then establish it again there.", setup_action_review);
    case monitor_changed:
    case monitor_clean:
        return step(title, setup_done, [NSString stringWithFormat:@"Last on %@.", day_text(facts.approved_at)],
                    setup_action_none);
    }
}

/*
 * notices_step — whether notifications reach the user.
 *
 * Inputs:
 *   facts — how things are
 *
 * Output: the step.
 */
static setup_step *
notices_step(setup_facts *facts)
{
    NSString *title = @"Notifications";

    if (!facts.notices_wanted) {
        return step(title, setup_advised, @"You switched them off under General: only the menu bar shows changes.",
                    setup_action_general);
    }
    switch (facts.notices) {
    case shared_notice_undecided:
        return step(title, setup_needed, @"macOS has not asked you for them yet.", setup_action_ask_notices);
    case shared_notice_refused:
        return step(title, setup_needed, @"macOS does not show Audit’s. Allow them in System Settings.",
                    setup_action_notices);
    case shared_notice_allowed:
        return step(title, setup_done, @"macOS shows them.", setup_action_none);
    }
}

/*
 * setup_steps — see setup.h.
 */
NSArray<setup_step *> *
setup_steps(setup_facts *facts)
{
    /* One step for both: each is needed only for the baseline. */
    NSString *storing = @"Touch ID or password, and the database";
    setup_step *approving = facts.database_problem != nil
        ? step(storing, setup_needed,
               [NSString stringWithFormat:@"The baseline cannot be stored: %@ Open Hermit OS Database Manager once.",
                                          facts.database_problem], setup_action_none)
        : facts.confirm_problem != nil
        ? step(storing, setup_needed, [@"You cannot confirm a baseline: " stringByAppendingString:facts.confirm_problem],
               setup_action_none)
        : step(storing, setup_done, @"You can confirm a baseline, and it can be stored.", setup_action_none);
    setup_step *login = facts.at_login
        ? step(@"Start at login", setup_done, @"Audit is there to tell you.", setup_action_none)
        : step(@"Start at login", setup_advised, @"After a restart, Audit tells you nothing until you open it.",
               setup_action_general);

    return @[ certificate_step(facts), helper_step(facts), running_step(facts), access_step(facts), approving,
              approved_step(facts), notices_step(facts), login ];
}

/*
 * setup_summary — see setup.h.
 */
NSString *
setup_summary(NSArray<setup_step *> *steps)
{
    NSUInteger left = 0, advised = 0;

    for (setup_step *each in steps) {
        left += each.state == setup_needed || each.state == setup_waiting;
        advised += each.state == setup_advised;
    }
    if (left > 0) {
        return left == 1 ? @"1 step is left before Audit is set up."
                         : [NSString stringWithFormat:@"%lu steps are left before Audit is set up.", (unsigned long)left];
    }
    return advised > 0 ? @"Everything Audit needs is in place. There is still a suggestion."
                       : @"Everything Audit needs is in place.";
}
