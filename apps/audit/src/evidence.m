/*
 * evidence.m — what there is to know about a finding.
 */
#import "evidence.h"

#import "audit_event.h"

#import <Security/Security.h>

#include <CommonCrypto/CommonDigest.h>
#include <glob.h>
#include <mach-o/fat.h>
#include <mach-o/loader.h>
#include <sys/stat.h>

/* The files of /etc as macOS came with them, on its sealed volume. */
static NSString *const originals = @"/System/Library/Templates/Data";

static const NSUInteger command_max = 200;      /* of an interpreter's arguments */
enum { admin_group = 80 };

@implementation startup_item
@end

/* ── Signatures ─────────────────────────────────────────────────────────── */

/*
 * meets — whether code meets a requirement, by what this Mac knows.
 *
 * Inputs:
 *   code — the code
 *   text — the requirement, in Security's language
 *
 * Output: YES if so.
 */
static BOOL
meets(SecStaticCodeRef code, CFStringRef text)
{
    SecRequirementRef requirement = NULL;
    BOOL met;

    if (SecRequirementCreateWithString(text, kSecCSDefaultFlags, &requirement) != errSecSuccess) {
        return NO;
    }
    met = SecStaticCodeCheckValidity(code, kSecCSDoNotValidateResources | kSecCSNoNetworkAccess, requirement) ==
          errSecSuccess;
    CFRelease(requirement);
    return met;
}

/*
 * is_own — whether a certificate is the user's: its private key is on this
 * Mac.
 *
 * Inputs:
 *   certificate — the certificate
 *
 * Output: YES if so.
 */
static BOOL
is_own(SecCertificateRef certificate)
{
    SecIdentityRef identity = NULL;

    if (SecIdentityCreateWithCertificate(NULL, certificate, &identity) != errSecSuccess) {
        return NO;
    }
    CFRelease(identity);
    return YES;
}

/*
 * evidence_signer — see evidence.h.
 */
NSString *
evidence_signer(NSString *path, signer_kind *kind)
{
    SecStaticCodeRef code = NULL;
    CFDictionaryRef copied = NULL;
    NSDictionary *signing;
    SecCertificateRef leaf;
    OSStatus status;
    NSString *text;

    if (SecStaticCodeCreateWithPath((__bridge CFURLRef)[NSURL fileURLWithPath:path], kSecCSDefaultFlags, &code) !=
        errSecSuccess) {
        *kind = signer_unreadable;
        return @"Its signature cannot be read.";
    }
    status = SecStaticCodeCheckValidity(code, kSecCSDoNotValidateResources | kSecCSNoNetworkAccess, NULL);
    SecCodeCopySigningInformation(code, kSecCSSigningInformation, &copied);
    signing = CFBridgingRelease(copied);
    leaf = (__bridge SecCertificateRef)[signing[(id)kSecCodeInfoCertificates] firstObject];

    if (status == errSecCSUnsigned) {
        *kind = signer_unsigned;
        text = @"Not signed at all.";
    } else if (status != errSecSuccess) {
        NSString *who = leaf != NULL ? CFBridgingRelease(SecCertificateCopySubjectSummary(leaf)) : nil;

        *kind = signer_broken;
        text = [NSString stringWithFormat:@"The signature does not match the program: %@.%@",
                                          CFBridgingRelease(SecCopyErrorMessageString(status, NULL)),
                                          who != nil ? [NSString stringWithFormat:@" It claims to be from %@.", who] : @""];
    } else if (leaf == NULL) {
        *kind = signer_nobody;
        text = @"Signed without a certificate: nothing says who made it.";
    } else if (meets(code, CFSTR("anchor apple"))) {
        *kind = signer_known;
        text = @"Made by Apple.";
    } else if (is_own(leaf)) {
        *kind = signer_own;
        text = @"Signed with the user's own certificate, whose private key is on this Mac.";
    } else if (meets(code, CFSTR("anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.9] exists"))) {
        *kind = signer_known;
        text = [NSString stringWithFormat:@"From the Mac App Store, by team %@.", signing[(id)kSecCodeInfoTeamIdentifier]];
    } else if (meets(code, CFSTR("anchor apple generic"))) {
        *kind = signer_known;
        text = [NSString stringWithFormat:@"Signed by “%@”, a name that Apple has verified%@.",
                                          CFBridgingRelease(SecCertificateCopySubjectSummary(leaf)),
                                          meets(code, CFSTR("notarized")) ? @", and notarized by Apple" : @""];
    } else {
        *kind = signer_unknown;
        text = [NSString stringWithFormat:@"Signed with a certificate Apple did not issue, which calls itself “%@”.",
                                          CFBridgingRelease(SecCertificateCopySubjectSummary(leaf))];
    }
    CFRelease(code);
    return text;
}

/*
 * is_program — whether a file is compiled code.
 *
 * Inputs:
 *   path — the file
 *
 * Output: YES if so.
 */
static BOOL
is_program(NSString *path)
{
    NSData *start = [[NSFileHandle fileHandleForReadingAtPath:path] readDataUpToLength:sizeof(uint32_t) error:nil];
    uint32_t magic = 0;

    if (start.length < sizeof magic) {
        return NO;
    }
    memcpy(&magic, start.bytes, sizeof magic);
    return magic == MH_MAGIC_64 || magic == FAT_CIGAM || magic == FAT_CIGAM_64;
}

/* ── Startup items ──────────────────────────────────────────────────────── */

/*
 * weak_place — the first of a file and the folders it is in that someone
 * other than root can change.  Administrators may change /Applications on
 * every Mac, so their group does not count.
 *
 * Inputs:
 *   path — the file
 *
 * Output: that place, or nil.
 */
static NSString *
weak_place(NSString *path)
{
    for (NSString *at = path; at.length > 1; at = at.stringByDeletingLastPathComponent) {
        struct stat info;
        BOOL by_group;

        if (stat(at.fileSystemRepresentation, &info) != 0) {
            continue;
        }
        by_group = (info.st_mode & S_IWGRP) != 0 && info.st_gid != 0 && info.st_gid != admin_group;
        if (info.st_uid != 0 || by_group || ((info.st_mode & S_IWOTH) != 0 && (info.st_mode & S_ISVTX) == 0)) {
            return at;
        }
    }
    return nil;
}

/*
 * describe — a job in sentences.
 *
 * Inputs:
 *   job       — the job, all but its text
 *   arguments — the words of its command
 *   signature — its program's, a sentence; nil for a script
 *
 * Output: the text.
 */
static NSString *
describe(startup_item *job, NSArray *arguments, NSString *signature)
{
    static NSSet<NSString *> *interpreters;
    static dispatch_once_t once;
    NSMutableString *text;

    dispatch_once(&once, ^{
        interpreters = [NSSet setWithArray:@[ @"sh", @"bash", @"zsh", @"dash", @"env", @"python", @"python3", @"perl",
                                              @"ruby", @"node", @"osascript", @"open", @"curl" ]];
    });
    if (job.program == nil) {
        return @"It names no program.";
    }
    text = [NSMutableString stringWithFormat:@"Runs %@%@.", job.program, job.as_root ? @" as root" : @""];
    /* What an interpreter does is in its arguments; another program's are its
     * own business, and may hold a password. */
    if ([interpreters containsObject:job.program.lastPathComponent]) {
        NSString *command = [arguments componentsJoinedByString:@" "];

        [text appendFormat:@" The command: %@", [command substringToIndex:MIN(command.length, command_max)]];
    }
    if (job.missing) {
        [text appendString:@" That program is not there."];
    } else if (job.program.isAbsolutePath) {
        [text appendFormat:@" That program: %@", signature ?: @"a script, or not readable."];
    }
    if (job.weak_place != nil) {
        [text appendFormat:@" Others than root can change %@, and so what runs as root.", job.weak_place];
    }
    return text;
}

/*
 * evidence_startup — see evidence.h.
 */
startup_item *
evidence_startup(NSString *path)
{
    NSData *bytes = [NSData dataWithContentsOfFile:path];
    NSDictionary *plist = bytes != nil ? [NSPropertyListSerialization propertyListWithData:bytes options:0 format:NULL
                                                                                     error:nil] : nil;
    startup_item *job = [[startup_item alloc] init];
    NSString *signature = nil;
    NSArray *arguments;
    signer_kind signer = signer_unreadable;

    if (![plist isKindOfClass:NSDictionary.class]) {
        return nil;
    }
    arguments = [plist[@"ProgramArguments"] isKindOfClass:NSArray.class] ? plist[@"ProgramArguments"] : @[];
    job.program = [plist[@"Program"] isKindOfClass:NSString.class] ? plist[@"Program"]
                : [arguments.firstObject isKindOfClass:NSString.class] ? arguments.firstObject
                : [plist[@"BundleProgram"] isKindOfClass:NSString.class] ? plist[@"BundleProgram"] : nil;
    job.as_root = [path containsString:@"/LaunchDaemons/"] &&
                  (![plist[@"UserName"] isKindOfClass:NSString.class] || [plist[@"UserName"] isEqualToString:@"root"]);
    if (job.program.isAbsolutePath) {
        job.missing = ![NSFileManager.defaultManager fileExistsAtPath:job.program];
        job.compiled = !job.missing && is_program(job.program);
        signature = job.compiled ? evidence_signer(job.program, &signer) : nil;
        job.signer = signer;
        job.weak_place = job.as_root && !job.missing ? weak_place(job.program.stringByResolvingSymlinksInPath) : nil;
    }
    job.text = describe(job, arguments, signature);
    return job;
}

/* ── Files ──────────────────────────────────────────────────────────────── */

/*
 * evidence_only_root — see evidence.h.
 */
BOOL
evidence_only_root(NSString *value)
{
    NSRange at = [value rangeOfString:@"mode "];
    unsigned mode = 0, user = 1, group = 0;

    return at.location != NSNotFound &&
           sscanf([value substringFromIndex:at.location].UTF8String, "mode %o, owner %u:%u", &mode, &user, &group) == 3 &&
           user == 0 && (mode & (S_IWGRP | S_IWOTH)) == 0;
}

/*
 * original_text — how a file of /etc compares with the one macOS came with.
 *
 * Inputs:
 *   path    — the file
 *   value   — its record's value, which starts with its SHA-256
 *   settled — set to YES when it is the same
 *
 * Output: a sentence, or "" when macOS comes with none.
 */
static NSString *
original_text(NSString *path, NSString *value, BOOL *settled)
{
    NSString *original = [originals stringByAppendingString:path];
    NSData *bytes;
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    NSMutableString *hash = [NSMutableString string];

    if (![NSFileManager.defaultManager fileExistsAtPath:original]) {
        return @"";
    }
    bytes = [NSData dataWithContentsOfFile:original];
    if (bytes == nil) {
        return @"macOS comes with such a file, which only root can compare it with.";
    }
    CC_SHA256(bytes.bytes, (CC_LONG)bytes.length, digest);
    for (size_t i = 0; i < sizeof digest; i++) {
        [hash appendFormat:@"%02x", digest[i]];
    }
    if (![value hasPrefix:hash]) {
        return @"Differs from the original that this version of macOS comes with.";
    }
    *settled = evidence_only_root(value);
    return @"Identical to the original that macOS comes with.";
}

/*
 * changed_text — when a file was last written.
 *
 * Inputs:
 *   path — the file
 *
 * Output: a sentence, or "".
 */
static NSString *
changed_text(NSString *path)
{
    NSDate *when = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil].fileModificationDate;
    NSDateFormatter *format = [[NSDateFormatter alloc] init];

    format.dateFormat = @"yyyy-MM-dd";
    return when != nil ? [NSString stringWithFormat:@"Last written on %@.", [format stringFromDate:when]] : @"";
}

/*
 * extension_path — where macOS keeps a system extension.
 *
 * Inputs:
 *   ident — its identifier
 *
 * Output: the bundle, or nil.
 */
static NSString *
extension_path(NSString *ident)
{
    NSString *pattern = [NSString stringWithFormat:@"/Library/SystemExtensions/*/%@.systemextension", ident];
    glob_t found = { 0 };
    NSString *path = nil;

    if (glob(pattern.fileSystemRepresentation, GLOB_NOSORT, NULL, &found) == 0 && found.gl_pathc > 0) {
        path = @(found.gl_pathv[0]);
    }
    globfree(&found);
    return path;
}

/*
 * evidence_for — see evidence.h.
 */
NSString *
evidence_for(finding *entry, BOOL *settled)
{
    NSString *path = audit_plain_text(entry.name), *value = entry.current;
    NSString *text;
    signer_kind signer;

    *settled = NO;
    if (value == nil || [entry.kind isEqualToString:@"setting"]) {
        return @"";
    }
    if ([entry.kind isEqualToString:@"program"]) {
        path = extension_path(path);
        return path != nil ? evidence_signer(path, &signer) : @"";
    }
    if ([value hasPrefix:@"folder"]) {
        *settled = evidence_only_root(value);
        return *settled ? @"A folder that only root can change." : @"A folder.";
    }
    if (![value containsString:@"mode "]) {         /* a bundle, recorded by its signer */
        return evidence_signer(path, &signer);
    }
    text = original_text(path, value, settled);
    if (*settled) {
        return text;
    }
    if ([path.pathExtension isEqualToString:@"plist"] && [path containsString:@"/Launch"]) {
        text = evidence_startup(path).text ?: @"What it runs cannot be read.";
    } else if (is_program(path)) {
        text = evidence_signer(path, &signer);
    }
    if (![NSFileManager.defaultManager isReadableFileAtPath:path]) {
        text = [text stringByAppendingString:@" Only its owner and root can read it."];
    }
    return [[NSString stringWithFormat:@"%@ %@", text, changed_text(path)]
        stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
}
