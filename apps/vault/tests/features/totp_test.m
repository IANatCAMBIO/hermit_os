/*
 * totp_test — one-time codes, on a scratch copy of the KDBX sample: an
 * otpauth:// URL (what the TOTP setup sheet takes, typed or from a QR
 * code) saved to an entry gives it time-based codes, and the generator the
 * entry's TOTP view builds from the entry's fields gives the RFC 6238 test
 * codes for the RFC's secret at the RFC's times; a 6-digit code is the
 * last six of the same value.
 */

#import "check.h"

/* RFC 6238's SHA-1 test secret, "12345678901234567890", in base 32. */
#define RFC_SECRET "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"

/*
 * code_at — the code the entry's TOTP view would show at a time.
 *
 * Inputs:
 *   entry — the entry
 *   time  — seconds since 1970
 *
 * Output: the code.
 */
static NSString *
code_at(KPKEntry *entry, NSTimeInterval time)
{
    KPKTimeOTPGenerator *generator = [[KPKTimeOTPGenerator alloc] initWithAttributes:entry.attributes];
    generator.time = time;
    return generator.string;
}

/*
 * main — run the checks.
 *
 * Inputs: none used
 * Output: 0 when every check passed, 1 otherwise.
 */
int
main(int argc, const char *argv[])
{
    @autoreleasepool {
        check_setup();

        MPDocument *document = check_open_sample(@"test_password_1234.kdbx");
        if (!check_unlock(document)) {
            return check_result();
        }
        KPKEntry *entry = document.tree.allEntries.firstObject;
        check(!entry.hasTimeOTP, @"totp: the sample entry has no one-time codes to begin with");

        KPKTimeOTPGenerator *setup = [[KPKTimeOTPGenerator alloc]
            initWithURL:@"otpauth://totp/Vault:test?secret=" RFC_SECRET "&digits=8&period=30&algorithm=SHA1"];
        check(setup.numberOfDigits == 8 && setup.timeSlice == 30, @"totp: the URL's digits and period are read");
        [setup saveToEntry:entry];
        check(entry.hasTimeOTP, @"totp: saved to the entry, it has time-based codes");

        check_str(code_at(entry, 59), @"94287082", @"totp: the code at 59 s is RFC 6238's 94287082");
        check_str(code_at(entry, 1111111109), @"07081804", @"totp: the code at 1111111109 s is RFC 6238's 07081804");
        check_str(code_at(entry, 2000000000), @"69279037", @"totp: the code at 2000000000 s is RFC 6238's 69279037");
        check(entry.timeOTP.length == 8, @"totp: the entry's current code has 8 digits");

        setup.numberOfDigits = 6;
        [setup saveToEntry:entry];
        check_str(code_at(entry, 1111111109), @"081804", @"totp: with 6 digits the code is the last six");
        return check_result();
    }
}
