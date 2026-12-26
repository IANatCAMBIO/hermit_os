/*
 * drives_test.m — the parts that only work things out: names, versions,
 * errors, addresses, the browser's request, and when a mount is stuck.
 */
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#import "credentials.h"
#import "google_session.h"
#import "google_sign_in.h"
#import "loopback_server.h"
#import "mount_health.h"
#import "mount_ident.h"
#import "provider_error.h"
#import "provider_item.h"
#import "provider_log.h"

#include "check.h"
#include "fakes.h"
#include "identity.h"

/*
 * item — a file's item, in a writable mount.
 */
static provider_item *
item(NSString *name, NSString *type, NSString *bytes)
{
    drive_file *file = [[drive_file alloc] init_with_json:fake_file(@"id-1", name, type, @"top", bytes)];

    return [[provider_item alloc] init_with_file:file parent:@"top" writable:YES];
}

/*
 * test_items — files, folders and documents as macOS sees them.
 */
static void
test_items(void)
{
    provider_item *text = item(@"a/b.txt", @"text/plain", @"hello");
    provider_item *folder = item(@"Photos", drive_folder_type, nil);
    provider_item *document = item(@"Plan", @"application/vnd.google-apps.document", nil);
    provider_item *form = item(@"Survey", @"application/vnd.google-apps.form", nil);
    NSDictionary *location = [NSPropertyListSerialization propertyListWithData:document.web_location options:0
                                                                        format:NULL error:NULL];
    NSData *before = text.itemVersion.contentVersion;

    check_str(text.filename, @"a:b.txt", @"item: a slash in a name");
    check_str(provider_drive_name(text.filename), @"a/b.txt", @"item: and back");
    check(text.documentSize.intValue == 5, "item: its size");
    check(text.contentModificationDate != nil && text.creationDate != nil, "item: dates, with and without fractions");
    check((text.capabilities & NSFileProviderItemCapabilitiesAllowsWriting) != 0, "item: can be written");
    check([folder.contentType.identifier isEqualToString:@"public.folder"] && folder.documentSize == nil,
          "folder: is one");
    check([document.filename hasPrefix:@"Plan ("] && [document.filename hasSuffix:@").webloc"],
          "document: a web location");
    check_str(document.filename, item(@"Plan", @"application/vnd.google-apps.document", nil).filename,
              @"document: of the same name each time");
    check_str(location[@"URL"], @"https://docs.google.com/document/d/id-1/edit", @"document: its address");
    check(document.documentSize.unsignedIntegerValue == document.web_location.length, "document: its size is exact");
    check((document.capabilities & NSFileProviderItemCapabilitiesAllowsWriting) == 0, "document: is not written");
    check_str(document.icon_name, @"docs", @"document: its picture");
    check_str(form.file.web_address, @"https://drive.google.com/open?id=id-1", @"form: its address");
    check(![item(@"a", @"text/plain", @"other").itemVersion.contentVersion isEqual:before],
          "version: other bytes, another version");
}

/*
 * test_names — what a mount's identifier says, and the client's file.
 */
static void
test_names(void)
{
    credentials *client = [[credentials alloc] init];

    check_str(mount_ident_make(nil, NO), @"ro_root", @"mount: My Drive, read only");
    check_str(mount_ident_make(@"0Ab", YES), @"rw_sharedDrive_0Ab", @"mount: a shared drive");
    check(mount_ident_writable(@"rw_root") && !mount_ident_writable(@"ro_root"), "mount: its access");
    check_str(mount_ident_shared_drive(@"ro_sharedDrive_0Ab"), @"0Ab", @"mount: which drive");
    check(mount_ident_shared_drive(@"rw_root") == nil, "mount: My Drive is no shared drive");

    check(![client read_client_file:[@"{\"web\":{\"client_id\":\"a\"}}" dataUsingEncoding:NSUTF8StringEncoding]] &&
          ![client read_client_file:[@"nonsense" dataUsingEncoding:NSUTF8StringEncoding]] && !client.has_client,
          "client: not from another kind of file");
    check([client read_client_file:[@"{\"installed\":{\"client_id\":\"a\",\"client_secret\":\"b\"}}"
                                       dataUsingEncoding:NSUTF8StringEncoding]] && client.has_client,
          "client: from Google's file");
}

/*
 * test_errors — which of macOS's errors each of ours is.
 */
static void
test_errors(void)
{
    static const struct {
        NSInteger status;
        NSString * __unsafe_unretained reason;
        NSFileProviderErrorCode code;
    } cases[] = {
        { 401, @"authError", NSFileProviderErrorNotAuthenticated },
        { 403, @"storageQuotaExceeded", NSFileProviderErrorInsufficientQuota },
        { 403, @"userRateLimitExceeded", NSFileProviderErrorServerUnreachable },
        { 403, @"insufficientFilePermissions", NSFileProviderErrorCannotSynchronize },
        { 404, @"notFound", NSFileProviderErrorNoSuchItem },
        { 429, @"", NSFileProviderErrorServerUnreachable },
        { 503, @"", NSFileProviderErrorServerUnreachable },
    };
    NSError *offline = [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorNotConnectedToInternet userInfo:nil];
    NSError *cancelled = [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorCancelled userInfo:nil];

    for (size_t i = 0; i < sizeof(cases) / sizeof(cases[0]); i++) {
        NSError *error = [NSError errorWithDomain:drive_error_domain code:cases[i].status
                                         userInfo:@{ drive_error_reason : cases[i].reason }];

        check(provider_error(error, @"x").code == cases[i].code,
              [NSString stringWithFormat:@"error: %ld %@", (long)cases[i].status, cases[i].reason]);
    }
    check(provider_error(offline, @"x").code == NSFileProviderErrorServerUnreachable, "error: offline");
    check(provider_error(cancelled, @"x").code == NSUserCancelledError, "error: cancelled");
    check(provider_error(google_error_make(google_error_signed_out, @""), @"x").code ==
          NSFileProviderErrorNotAuthenticated, "error: signed out");
    check(provider_error(nil, @"x") == nil, "error: none");
}

/*
 * test_sign_in — the page asked for, and the browser coming back.
 */
static void
test_sign_in(void)
{
    /* The example of RFC 7636, appendix B. */
    NSURL *page = google_sign_in_page(@"client", @"http://127.0.0.1:1", @"state-1",
                                      @"dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk");
    NSError *error = nil;
    __block NSDictionary *came = nil;
    __block NSString *shown = nil;
    loopback_server *server = [[loopback_server alloc] init_with_answer:^NSString *(NSDictionary *values) {
        came = values;
        return @"Hello";
    } error:&error];
    NSURL *back = [NSURL URLWithString:[server.address stringByAppendingString:@"/?code=4%2Fabc&state=s"]];

    check([page.query containsString:@"code_challenge=E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"],
          "sign-in: the challenge");
    check([page.query containsString:@"state=state-1"], "sign-in: the state");
    check_str([[NSString alloc] initWithData:google_form_body(@{ @"b" : @"1+2&3", @"a" : @"ü" })
                                    encoding:NSUTF8StringEncoding], @"a=%C3%BC&b=1%2B2%263", @"sign-in: a form");
    check(loopback_query(@"POST /?a=b HTTP/1.1\r\n").count == 0 && loopback_query(@"").count == 0,
          "loopback: other requests carry nothing");
    if (check(server != nil, "loopback: listening")) {
        [[NSURLSession.sharedSession dataTaskWithURL:back completionHandler:^(NSData *data, NSURLResponse *response,
                                                                              NSError *problem) {
            shown = [[NSString alloc] initWithData:data ?: [NSData data] encoding:NSUTF8StringEncoding];
        }] resume];
        check_wait(^bool { return shown != nil; }, 5);
        check_str(came[@"code"], @"4/abc", @"loopback: the code");
        check([shown containsString:@"Hello"], "loopback: the page shown");
        [server stop];
    }
}

/*
 * test_health — when a mount is called stuck, and that it is told once.
 */
static void
test_health(void)
{
    health_record *record = [[health_record alloc] init];
    NSDate *start = [NSDate date];

    check([record state_at:start] == mount_state_checking, "health: not checked yet");
    [record checked:NO at:start];
    check([record state_at:[start dateByAddingTimeInterval:30]] == mount_state_checking, "health: failing just now");
    [record checked:NO at:[start dateByAddingTimeInterval:60]];
    check([record state_at:[start dateByAddingTimeInterval:95]] == mount_state_stuck, "health: failing for long");
    check([record should_tell_at:[start dateByAddingTimeInterval:95]] &&
          ![record should_tell_at:[start dateByAddingTimeInterval:99]], "health: told once");
    [record checked:YES at:[start dateByAddingTimeInterval:100]];
    check([record state_at:[start dateByAddingTimeInterval:100]] == mount_state_ok, "health: answers again");
}

/*
 * test_log — which lines are errors, and whose.
 */
static void
test_log(void)
{
    check(provider_log_kind(@"fileproviderd using default domain") == log_line_plain, "log: default is no fault");
    check(provider_log_kind(@"iCloud: upload failed") == log_line_error, "log: another provider's error");
    check(provider_log_kind(@DRIVES_EXTENSION_ID "/ro_root ‼️ HTTP 503") == log_line_mount_error,
          "log: a mount's error");
    check(provider_log_kind(@DRIVES_EXTENSION_ID "/ro_root ‼️ itemNotFound") == log_line_plain,
          "log: one macOS settles itself");
}

/*
 * main — run them.
 */
int
main(void)
{
    @autoreleasepool {
        check_sandbox();
        test_items();
        test_names();
        test_errors();
        test_sign_in();
        test_health();
        test_log();
    }
    return check_result();
}
