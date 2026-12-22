/*
 * browser_fill_test — what Vault tells Browser (browser_fill.h), on a
 * scratch copy of the KDBX sample: which entries are for a site (the page's
 * host or a domain it is under, the same port, never a lookalike, a shared
 * suffix or an IP address's tail), the closest first; that nothing is
 * listed while the database is locked; that a login and a one-time code
 * are handed out only for an entry of the site asked about; and that a
 * request of the wrong shape is refused. The socket itself is Browser's
 * test (apps/browser/tests/features/vault_test.m), against a stand-in.
 */

#import "check.h"
#import "browser_fill.h"

/* RFC 6238's SHA-1 test secret, "12345678901234567890", in base 32. */
#define RFC_SECRET "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"

/*
 * add_entry — a new entry in the document's root group.
 *
 * Inputs:
 *   document — the unlocked document
 *   title    — the entry's title
 *   url      — its URL field
 *
 * Output: the entry, with user name "user" and password "secret".
 */
static KPKEntry *
add_entry(MPDocument *document, NSString *title, NSString *url)
{
    KPKEntry *entry = [[KPKEntry alloc] init];
    entry.title    = title;
    entry.url      = url;
    entry.username = @"user";
    entry.password = @"secret";
    [entry addToGroup:document.root];
    return entry;
}

/*
 * matches — does an entry with a URL match a site?
 *
 * Inputs:
 *   url        — the entry's URL field
 *   host, port — the page's site
 *
 * Output: YES when browser_fill_match finds it for the site.
 */
static BOOL
matches(NSString *url, NSString *host, NSInteger port)
{
    KPKEntry *entry = [[KPKEntry alloc] init];
    entry.url = url;
    return browser_fill_match(entry, host, port) > 0;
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

        check(matches(@"https://example.com/login", @"example.com", 443), @"match: the same host");
        check(matches(@"example.com/login", @"login.example.com", 443), @"match: a host under the entry's domain, no scheme");
        check(!matches(@"https://login.example.com", @"example.com", 443), @"match: never the domain above the entry's");
        check(!matches(@"https://example.com", @"badexample.com", 443), @"match: never a lookalike");
        check(!matches(@"https://co.uk", @"example.co.uk", 443), @"match: never a shared suffix");
        check(!matches(@"https://0.1", @"10.0.0.1", 443), @"match: never the tail of an IP address");
        check(!matches(@"https://example.com:8443", @"example.com", 443), @"match: never another port");
        check(matches(@"https://example.com:8443", @"example.com", 8443), @"match: the port the URL names");
        check(!matches(@"ftp://example.com", @"example.com", 443), @"match: never a scheme other than HTTP(S)");
        check(!matches(@"", @"example.com", 443), @"match: never an entry without a URL");

        MPDocument *document = check_open_sample(@"test_password_1234.kdbx");
        [NSDocumentController.sharedDocumentController addDocument:document];
        NSDictionary *list = @{ @"op": @"list", @"host": @"login.example.com", @"port": @443 };

        NSDictionary *answer = browser_fill_answer(list);
        check([answer[@"ok"] isEqual:@YES] && [answer[@"locked"] isEqual:@YES] && [answer[@"entries"] count] == 0,
              @"locked: Vault says so and lists nothing");
        answer = browser_fill_answer(@{ @"op": @"get", @"host": @"login.example.com", @"port": @443, @"id": @"x", @"want": @"login" });
        check([answer[@"ok"] isEqual:@NO], @"locked: nothing is handed out");

        if (!check_unlock(document)) {
            return check_result();
        }
        KPKEntry *broad = add_entry(document, @"Broad", @"https://example.com");
        KPKEntry *close = add_entry(document, @"Close", @"https://login.example.com/sign-in");
        add_entry(document, @"Other", @"https://example.org");
        KPKTimeOTPGenerator *otp = [[KPKTimeOTPGenerator alloc] initWithURL:@"otpauth://totp/Vault:test?secret=" RFC_SECRET];
        [otp saveToEntry:close];

        answer = browser_fill_answer(list);
        NSArray *rows = answer[@"entries"];
        check([answer[@"locked"] isEqual:@NO] && rows.count == 2, @"list: the two entries for the site, not the other");
        check([rows.firstObject[@"title"] isEqual:@"Close"] && [rows.lastObject[@"title"] isEqual:@"Broad"],
              @"list: the closest match first");
        check([rows.firstObject[@"password"] isEqual:@YES] && [rows.firstObject[@"otp"] isEqual:@YES]
              && [rows.lastObject[@"otp"] isEqual:@NO], @"list: says whether there is a password and a code");
        check(![[rows.firstObject allValues] containsObject:@"secret"], @"list: never a password itself");

        answer = browser_fill_answer(@{ @"op": @"get", @"host": @"login.example.com", @"port": @443,
                                        @"id": broad.uuid.UUIDString, @"want": @"login" });
        check([answer[@"username"] isEqual:@"user"] && [answer[@"password"] isEqual:@"secret"], @"get: the login of an entry for the site");
        answer = browser_fill_answer(@{ @"op": @"get", @"host": @"login.example.com", @"port": @443,
                                        @"id": close.uuid.UUIDString, @"want": @"otp" });
        check([answer[@"otp"] length] == 6, @"get: the entry's one-time code");
        answer = browser_fill_answer(@{ @"op": @"get", @"host": @"login.example.com", @"port": @443,
                                        @"id": broad.uuid.UUIDString, @"want": @"otp" });
        check([answer[@"ok"] isEqual:@NO], @"get: no code from an entry without one");
        answer = browser_fill_answer(@{ @"op": @"get", @"host": @"example.org", @"port": @443,
                                        @"id": broad.uuid.UUIDString, @"want": @"login" });
        check([answer[@"ok"] isEqual:@NO], @"get: nothing from an entry for another site");

        check([browser_fill_answer(@[])[@"ok"] isEqual:@NO], @"refused: not an object");
        check([browser_fill_answer(@{ @"op": @"list", @"host": @"example.com" })[@"ok"] isEqual:@NO], @"refused: no port");
        check([browser_fill_answer(@{ @"op": @"delete", @"host": @"example.com", @"port": @443 })[@"ok"] isEqual:@NO],
              @"refused: an unknown op");

        [NSDocumentController.sharedDocumentController removeDocument:document];
        return check_result();
    }
}
