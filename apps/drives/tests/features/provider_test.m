/*
 * provider_test.m — the extension asked what macOS asks it, with a made-up
 * Google Drive behind it: listing, opening, making, changing, moving,
 * deleting, following changes, packages, asking twice, and trouble passing.
 */
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#import "package.h"
#import "provider_extension.h"

#include "check.h"
#include "fakes.h"

static const double limit = 5.0;

/* Collects what an enumerator tells macOS. */
@interface observer : NSObject <NSFileProviderEnumerationObserver, NSFileProviderChangeObserver>
@property (nonatomic, readonly) NSMutableArray<id<NSFileProviderItem>> *items;
@property (nonatomic, readonly) NSMutableArray<NSString *> *gone;
@property (nonatomic) NSError *error;
@property (nonatomic) NSString *mark;
@property (atomic) BOOL done;
@end

@implementation observer

/*
 * init — nothing seen yet.
 *
 * Output: the observer.
 */
- (instancetype)
init
{
    self = [super init];
    _items = [NSMutableArray array];
    _gone = [NSMutableArray array];
    return self;
}

/*
 * didEnumerateItems: — some of what a folder holds.
 *
 * Inputs:
 *   items — the items
 */
- (void)
didEnumerateItems:(NSArray<id<NSFileProviderItem>> *)items
{
    [self.items addObjectsFromArray:items];
}

/*
 * finishEnumeratingUpToPage: — a page is complete.
 *
 * Inputs:
 *   page — the next, or nil
 */
- (void)
finishEnumeratingUpToPage:(NSFileProviderPage)page
{
    self.done = YES;
}

/*
 * finishEnumeratingWithError: — it failed.
 *
 * Inputs:
 *   error — why
 */
- (void)
finishEnumeratingWithError:(NSError *)error
{
    self.error = error;
    self.done = YES;
}

/*
 * didUpdateItems: — some items are new or changed.
 *
 * Inputs:
 *   items — the items
 */
- (void)
didUpdateItems:(NSArray<id<NSFileProviderItem>> *)items
{
    [self.items addObjectsFromArray:items];
}

/*
 * didDeleteItemsWithIdentifiers: — some items are gone.
 *
 * Inputs:
 *   idents — their identifiers
 */
- (void)
didDeleteItemsWithIdentifiers:(NSArray<NSFileProviderItemIdentifier> *)idents
{
    [self.gone addObjectsFromArray:idents];
}

/*
 * finishEnumeratingChangesUpToSyncAnchor:moreComing: — the changes are
 * complete.
 *
 * Inputs:
 *   anchor — the mark to ask from next time
 *   more   — whether there are more already
 */
- (void)
finishEnumeratingChangesUpToSyncAnchor:(NSFileProviderSyncAnchor)anchor moreComing:(BOOL)more
{
    self.mark = [[NSString alloc] initWithData:anchor encoding:NSUTF8StringEncoding];
    self.done = YES;
}

/*
 * names — the items' names, in order.
 */
- (NSString *)
names
{
    return [[[self.items valueForKey:@"filename"] sortedArrayUsingSelector:@selector(compare:)]
        componentsJoinedByString:@", "];
}

@end

/* What a file is asked to become: macOS's template for a new or changed one. */
@interface wish : NSObject <NSFileProviderItem>
@property (nonatomic, copy) NSFileProviderItemIdentifier itemIdentifier, parentItemIdentifier;
@property (nonatomic, copy) NSString *filename;
@property (nonatomic, copy) UTType *contentType;
@end

@implementation wish
@end

/*
 * make_wish — one.
 */
static wish *
make_wish(NSString *ident, NSString *parent, NSString *name, UTType *type)
{
    wish *made = [[wish alloc] init];

    made.itemIdentifier = ident;
    made.parentItemIdentifier = parent;
    made.filename = name;
    made.contentType = type;
    return made;
}

/*
 * list — what a folder holds, by way of the extension.
 */
static observer *
list(provider_extension *extension, NSString *folder)
{
    observer *seen = [[observer alloc] init];

    [[extension enumeratorForContainerItemIdentifier:folder request:[[NSFileProviderRequest alloc] init] error:NULL]
        enumerateItemsForObserver:seen startingAtPage:NSFileProviderInitialPageSortedByName];
    check_wait(^bool { return seen.done; }, limit);
    return seen;
}

/*
 * changes — what changed since a mark.
 */
static observer *
changes(provider_extension *extension, NSString *mark)
{
    observer *seen = [[observer alloc] init];

    [[extension enumeratorForContainerItemIdentifier:NSFileProviderWorkingSetContainerItemIdentifier
                                             request:[[NSFileProviderRequest alloc] init]
                                               error:NULL]
        enumerateChangesForObserver:seen fromSyncAnchor:[mark dataUsingEncoding:NSUTF8StringEncoding]];
    check_wait(^bool { return seen.done; }, limit);
    return seen;
}

/*
 * create — make a file, or a folder if there are no contents.
 */
static id<NSFileProviderItem>
create(provider_extension *extension, wish *wanted, NSURL *contents, NSError **error)
{
    __block BOOL done = NO;
    __block id<NSFileProviderItem> made;
    __block NSError *problem;

    [extension createItemBasedOnTemplate:wanted fields:NSFileProviderItemContents contents:contents options:0
                                 request:[[NSFileProviderRequest alloc] init]
                       completionHandler:^(NSFileProviderItem item, NSFileProviderItemFields fields, BOOL fetch,
                                           NSError *failure) {
        made = item;
        problem = failure;
        done = YES;
    }];
    check_wait(^bool { return done; }, limit);
    if (error != NULL) {
        *error = problem;
    }
    return made;
}

/*
 * modify — change a file.
 */
static id<NSFileProviderItem>
modify(provider_extension *extension, wish *wanted, NSFileProviderItemFields fields, NSURL *contents, NSError **error)
{
    NSFileProviderItemVersion *version = [[NSFileProviderItemVersion alloc] initWithContentVersion:[NSData data]
                                                                                   metadataVersion:[NSData data]];
    __block BOOL done = NO;
    __block id<NSFileProviderItem> made;
    __block NSError *problem;

    [extension modifyItem:wanted baseVersion:version changedFields:fields contents:contents options:0
        request:[[NSFileProviderRequest alloc] init] completionHandler:^(NSFileProviderItem item, NSFileProviderItemFields left, BOOL fetch,
                                                                       NSError *failure) {
        made = item;
        problem = failure;
        done = YES;
    }];
    check_wait(^bool { return done; }, limit);
    if (error != NULL) {
        *error = problem;
    }
    return made;
}

/*
 * delete_file — delete one.
 */
static NSError *
delete_file(provider_extension *extension, NSString *ident)
{
    NSFileProviderItemVersion *version = [[NSFileProviderItemVersion alloc] initWithContentVersion:[NSData data]
                                                                                   metadataVersion:[NSData data]];
    __block BOOL done = NO;
    __block NSError *problem;

    [extension deleteItemWithIdentifier:ident baseVersion:version options:0 request:[[NSFileProviderRequest alloc] init]
                      completionHandler:^(NSError *error) {
        problem = error;
        done = YES;
    }];
    check_wait(^bool { return done; }, limit);
    return problem;
}

/*
 * fetch — what macOS is given for a file or a package.
 */
static NSURL *
fetch(provider_extension *extension, NSString *ident, NSError **error)
{
    __block BOOL done = NO;
    __block NSURL *found;
    __block NSError *problem;

    [extension fetchContentsForItemWithIdentifier:ident version:nil request:[[NSFileProviderRequest alloc] init]
                                completionHandler:^(NSURL *file, NSFileProviderItem item, NSError *failure) {
        found = file;
        problem = failure;
        done = YES;
    }];
    check_wait(^bool { return done; }, limit);
    if (error != NULL) {
        *error = problem;
    }
    return found;
}

/*
 * open_file — a file's bytes.
 */
static NSString *
open_file(provider_extension *extension, NSString *ident, NSError **error)
{
    NSURL *found = fetch(extension, ident, error);

    return found != nil ? [NSString stringWithContentsOfURL:found encoding:NSUTF8StringEncoding error:NULL] : nil;
}

/*
 * local_file — a file on the Mac to upload.
 */
static NSURL *
local_file(NSString *text)
{
    NSURL *file = [NSURL fileURLWithPath:[NSHomeDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString]];

    [text writeToURL:file atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    return file;
}

/* What macOS was told is over: the errors' codes. */
static NSMutableArray<NSNumber *> *signalled;

/*
 * extension_for — the extension on a mount of the made-up drive.
 */
static provider_extension *
extension_for(NSString *ident, drive_client *client)
{
    provider_health *health = [[provider_health alloc]
        init_with_signal:^(NSFileProviderErrorCode code, void (^done)(NSError *)) {
            @synchronized (fake_google.class) {
                [signalled addObject:@(code)];
            }
            done(nil);
        } spacing:0];

    return [[provider_extension alloc]
        init_with_mount:[[provider_mount alloc] init_with_ident:ident name:@"My Drive" client:client health:health]];
}

/*
 * live_named — how many files of a name are in the made-up drive, the trash
 * left out.
 */
static NSUInteger
live_named(NSString *name)
{
    @synchronized (fake_google.class) {
        return [fake_files.allValues filteredArrayUsingPredicate:
                   [NSPredicate predicateWithFormat:@"name == %@ AND trashed == NO", name]].count;
    }
}

/*
 * test_reading — listing and opening.
 */
static void
test_reading(provider_extension *extension)
{
    observer *top = list(extension, NSFileProviderRootContainerItemIdentifier);
    observer *inside;
    NSUInteger asked;
    NSError *error = nil;

    check([[top names] hasPrefix:@"Photos, Plan ("] && [[top names] hasSuffix:@"a.txt, b.txt"],
          [@"list: the top folder, over two pages: " stringByAppendingString:[top names]]);
    check([[top.items valueForKey:@"parentItemIdentifier"]
              indexOfObjectPassingTest:^BOOL(id parent, NSUInteger i, BOOL *stop) {
                  return ![parent isEqual:NSFileProviderRootContainerItemIdentifier];
              }] == NSNotFound, "list: all in the mount's top folder");

    check_wait(^bool {
        @synchronized (fake_google.class) {
            return [fake_requests filteredArrayUsingPredicate:
                       [NSPredicate predicateWithFormat:@"SELF ENDSWITH '/files'"]].count >= 3;
        }
    }, limit);
    check_spin(0.2);
    asked = fake_requests.count;
    inside = list(extension, @"photos");
    check_str([inside names], @"sea.jpg", @"list: a folder in it");
    check(fake_requests.count == asked, "list: which had been read ahead");

    check_str(open_file(extension, @"a", NULL), @"hello", @"open: a file's bytes");
    check([open_file(extension, @"plan", NULL) containsString:@"docs.google.com/document/d/plan"],
          "open: a document's web location");
    check(open_file(extension, @"none", &error) == nil && error.code == NSFileProviderErrorNoSuchItem,
          "open: a file that is not there");
    check(open_file(extension, @"loose", &error) == nil && error.code == NSFileProviderErrorNoSuchItem,
          "open: nor one that is in no folder");
}

/*
 * test_changing — making, changing, renaming, moving and deleting.
 */
static void
test_changing(provider_extension *extension)
{
    NSString *top = NSFileProviderRootContainerItemIdentifier;
    NSString *text = @"line\r\n--not-a-boundary\r\nü";
    NSError *error = nil;
    id<NSFileProviderItem> made = create(extension, make_wish(@"w", top, @"n:1.txt", UTTypePlainText),
                                         local_file(text), &error);

    check_str(made.filename, @"n:1.txt", @"make: a file");
    check_str(fake_file_value(made.itemIdentifier, @"name"), @"n/1.txt", @"make: its name in Google Drive");
    check_str(fake_file_value(made.itemIdentifier, @"bytes"), text, @"make: its bytes, unharmed");
    check([list(extension, top).items filteredArrayUsingPredicate:
              [NSPredicate predicateWithFormat:@"filename == 'n:1.txt'"]].count == 1, "make: listed at once");
    made = create(extension, make_wish(@"w", @"photos", @"Trip", UTTypeFolder), nil, NULL);
    check_str(made.parentItemIdentifier, @"photos", @"make: a folder in a folder");
    create(extension, make_wish(@"w", top, @".DS_Store", UTTypeData), local_file(@"x"), &error);
    check(error.code == NSFileProviderErrorExcludedFromSync, "make: not the Mac's own litter");

    made = modify(extension, make_wish(@"a", @"photos", @"c.txt", UTTypePlainText),
                  NSFileProviderItemContents | NSFileProviderItemFilename | NSFileProviderItemParentItemIdentifier,
                  local_file(@"changed"), &error);
    check(error == nil && [made.filename isEqualToString:@"c.txt"] &&
          [made.parentItemIdentifier isEqualToString:@"photos"], "change: name, place and bytes together");
    check_str(fake_file_value(@"a", @"bytes"), @"changed", @"change: the bytes");
    check_str([fake_file_value(@"a", @"parents") firstObject], @"photos", @"change: the place");
    made = modify(extension, make_wish(@"a", @"photos", @"c.txt", UTTypePlainText),
                  NSFileProviderItemContentModificationDate, nil, &error);
    check(made != nil && error == nil, "change: a date alone is no trouble");
    fake_failure = 403;
    fake_failure_reason = @"storageQuotaExceeded";
    modify(extension, make_wish(@"a", @"photos", @"c.txt", UTTypePlainText), NSFileProviderItemContents,
           local_file(@"more"), &error);
    check(error.code == NSFileProviderErrorInsufficientQuota, "change: a full drive is said to be");
    fake_failure_reason = @"backendError";

    made = modify(extension, make_wish(@"b", NSFileProviderTrashContainerItemIdentifier, @"b.txt", UTTypePlainText),
                  NSFileProviderItemParentItemIdentifier, nil, &error);
    check(made == nil && error == nil && [fake_file_value(@"b", @"trashed") boolValue],
          "trash: Google Drive's own");
    check(delete_file(extension, @"a") == nil && [fake_file_value(@"a", @"trashed") boolValue],
          "delete: into the trash");
    check(delete_file(extension, @"none") == nil, "delete: one that is gone already is done");
}

/*
 * test_read_only — nothing changes in a read-only mount.
 */
static void
test_read_only(provider_extension *extension)
{
    NSError *error = nil;

    create(extension, make_wish(@"w", NSFileProviderRootContainerItemIdentifier, @"x", UTTypeFolder), nil, &error);
    check(error.code == NSFileProviderErrorCannotSynchronize, "read only: nothing made");
    modify(extension, make_wish(@"sea", @"photos", @"x", UTTypeJPEG), NSFileProviderItemFilename, nil, &error);
    check(error.code == NSFileProviderErrorCannotSynchronize, "read only: nothing renamed");
    check(delete_file(extension, @"sea") != nil && ![fake_file_value(@"sea", @"trashed") boolValue],
          "read only: nothing deleted");
}

/*
 * test_following — changes made elsewhere.
 */
static void
test_following(provider_extension *extension)
{
    observer *seen;

    fake_changes = @[
        @{ @"fileId" : @"sea", @"file" : fake_files[@"sea"] },
        @{ @"fileId" : @"lost", @"removed" : @YES },
        @{ @"fileId" : @"a", @"file" : fake_files[@"a"] },              /* in the trash */
        @{ @"fileId" : @"loose", @"file" : fake_files[@"loose"] },      /* in no folder */
        @{ @"fileId" : @"top", @"file" : fake_files[@"top"] },          /* the top folder itself */
    ];
    seen = changes(extension, @"mark-1");
    check_str([seen names], @"sea.jpg", @"changes: only what is in the mount");
    check([seen.gone containsObject:@"lost"] && [seen.gone containsObject:@"a"], "changes: deleted and trashed");
    check_str(seen.mark, @"mark-2", @"changes: the next mark");
    check(changes(extension, @"old").error.code == NSFileProviderErrorSyncAnchorExpired, "changes: a mark too old");
}

/*
 * test_package — a package goes up whole, comes back as it was, and is
 * brought in line when it is saved again.
 */
static void
test_package(provider_extension *extension)
{
    NSFileManager *files = NSFileManager.defaultManager;
    NSString *top = NSFileProviderRootContainerItemIdentifier, *version;
    NSURL *song = [NSURL fileURLWithPath:[NSHomeDirectory() stringByAppendingPathComponent:@"Song.rtfd"]];
    NSURL *media = [song URLByAppendingPathComponent:@"Media"], *back;
    id<NSFileProviderItem> made;
    NSError *error = nil;
    NSUInteger asked;

    [files createDirectoryAtURL:media withIntermediateDirectories:YES attributes:nil error:NULL];
    for (NSString *name in @[ @"TXT.rtf", @"run", @"old", @".DS_Store", @"Media/a:b.wav", @"Media/empty" ]) {
        [[name isEqualToString:@"Media/empty"] ? @"" : name writeToURL:[song URLByAppendingPathComponent:name]
                                                            atomically:NO encoding:NSUTF8StringEncoding error:NULL];
    }
    [files setAttributes:@{ NSFilePosixPermissions : @0755 }
            ofItemAtPath:[song URLByAppendingPathComponent:@"run"].path error:NULL];
    [files createSymbolicLinkAtPath:[song URLByAppendingPathComponent:@"Current"].path withDestinationPath:@"Media"
                              error:NULL];

    /* It breaks off on the way: nothing half made is shown. */
    fake_failure_after = 6;
    fake_failure = 503;
    made = create(extension, make_wish(@"song", top, @"Song.rtfd", UTTypeRTFD), song, &error);
    check(made == nil && error.code == NSFileProviderErrorServerUnreachable, "package: a failure on the way is told");
    check(![[list(extension, top) names] containsString:@"Song"], "package: and nothing is shown of it");

    made = create(extension, make_wish(@"song", top, @"Song.rtfd", UTTypeRTFD), song, &error);
    check(made != nil && error == nil, "package: made at the second try");
    check(live_named(@"Song.rtfd") == 1 && live_named(@"TXT.rtf") == 1 && live_named(@"a/b.wav") == 1,
          "package: each part is there once");
    check(live_named(@".DS_Store") == 0, "package: without the Mac's own litter");
    check([made.contentType conformsToType:UTTypePackage], "package: still one to macOS");
    check([[list(extension, top) names] containsString:@"Song.rtfd"], "package: listed");
    fake_changes = @[ @{ @"fileId" : made.itemIdentifier, @"file" : fake_files[made.itemIdentifier] } ];
    for (NSString *ident in fake_files.allKeys) {
        if ([fake_files[ident][@"parents"] containsObject:made.itemIdentifier]) {
            fake_changes = [fake_changes arrayByAddingObject:@{ @"fileId" : ident, @"file" : fake_files[ident] }];
        }
    }
    check(fake_changes.count == 6, "package: its parts are among the changes");
    check_str([changes(extension, @"mark-1") names], @"Song.rtfd", @"package: which are told of as one");

    check_str([list(extension, made.itemIdentifier) names], @"Current, Media, TXT.rtf, old, run",
              @"package: listed as a folder, it has its parts");

    back = fetch(extension, made.itemIdentifier, &error);
    check_str([NSString stringWithContentsOfURL:[back URLByAppendingPathComponent:@"Media/a:b.wav"]
                                       encoding:NSUTF8StringEncoding error:NULL], @"Media/a:b.wav",
              @"package: comes back, folders and all");
    check([[NSData dataWithContentsOfURL:[back URLByAppendingPathComponent:@"Media/empty"]] length] == 0 &&
          [files fileExistsAtPath:[back URLByAppendingPathComponent:@"Media/empty"].path],
          "package: an empty part too");
    check([files isExecutableFileAtPath:[back URLByAppendingPathComponent:@"run"].path] &&
          ![files isExecutableFileAtPath:[back URLByAppendingPathComponent:@"TXT.rtf"].path],
          "package: programs in it still run");
    check_str([files destinationOfSymbolicLinkAtPath:[back URLByAppendingPathComponent:@"Current"].path error:NULL],
              @"Media", @"package: links in it lead where they did");

    version = [[NSString alloc] initWithData:made.itemVersion.contentVersion encoding:NSUTF8StringEncoding];
    [files removeItemAtURL:[song URLByAppendingPathComponent:@"old"] error:NULL];
    [@"new words" writeToURL:[song URLByAppendingPathComponent:@"TXT.rtf"] atomically:NO encoding:NSUTF8StringEncoding
                       error:NULL];
    asked = fake_requests.count;
    made = modify(extension, make_wish(made.itemIdentifier, top, @"Song.rtfd", UTTypeRTFD),
                  NSFileProviderItemContents, song, &error);
    check(made != nil && live_named(@"old") == 0 && live_named(@"run") == 1, "package: a part taken out is gone there");
    check([[fake_requests subarrayWithRange:NSMakeRange(asked, fake_requests.count - asked)]
              filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF CONTAINS '/upload/'"]].count == 1,
          "package: only the part that changed is sent");
    check(![version isEqualToString:[[NSString alloc] initWithData:made.itemVersion.contentVersion
                                                          encoding:NSUTF8StringEncoding]],
          "package: a new version, for other Macs");
    check_str([NSString stringWithContentsOfURL:[fetch(extension, made.itemIdentifier, NULL)
                                                    URLByAppendingPathComponent:@"TXT.rtf"]
                                       encoding:NSUTF8StringEncoding error:NULL], @"new words",
              @"package: the new bytes come back");

    /* A folder with such a name that Drives did not send. */
    fake_file(@"plain", @"Theirs.rtfd", drive_folder_type, @"photos", nil);
    fake_file(@"flat", @"Flat.pages", @"application/zip", @"photos", @"zip");
    fake_file(@"evil", @"..", @"text/plain", made.itemIdentifier, @"x")[drive_tags_field] =
        @{ @"drives_part" : @"file" };
    changes(extension, @"mark-1");          /* has the listings read again */
    for (id<NSFileProviderItem> item in list(extension, @"photos").items) {
        if ([item.itemIdentifier isEqualToString:@"plain"]) {
            check([item.contentType isEqual:UTTypeFolder], "package: a plain folder of such a name stays one");
        } else if ([item.itemIdentifier isEqualToString:@"flat"]) {
            check(![item.contentType conformsToType:UTTypeDirectory], "package: and a file stays a file");
        }
    }
    check(fetch(extension, made.itemIdentifier, NULL) != nil, "package: a part cannot name a place outside it");
}

/*
 * test_twice — macOS asks again for what was made already, not having had
 * the answer.
 */
static void
test_twice(provider_extension *extension)
{
    NSString *top = NSFileProviderRootContainerItemIdentifier;
    id<NSFileProviderItem> first, second;

    first = create(extension, make_wish(@"again", top, @"again.txt", UTTypePlainText), local_file(@"one"), NULL);
    second = create(extension, make_wish(@"again", top, @"again.txt", UTTypePlainText), local_file(@"two"), NULL);
    check_str(second.itemIdentifier, first.itemIdentifier, @"twice: the same file");
    check(live_named(@"again.txt") == 1, "twice: there is one of it");
    check_str(fake_file_value(first.itemIdentifier, @"bytes"), @"two", @"twice: with the latest bytes");
    create(extension, make_wish(@"other", top, @"again.txt", UTTypePlainText), local_file(@"one"), NULL);
    check(live_named(@"again.txt") == 2, "twice: another file of the name is another file");
    first = create(extension, make_wish(@"box", top, @"Box", UTTypeFolder), nil, NULL);
    second = create(extension, make_wish(@"box", top, @"Box", UTTypeFolder), nil, NULL);
    check([first.itemIdentifier isEqualToString:second.itemIdentifier] && live_named(@"Box") == 1, "twice: a folder");
}

/*
 * test_trouble — macOS is told when what held items back is over.
 */
static void
test_trouble(drive_client *client)
{
    provider_extension *extension = extension_for(@"rw_root", client);
    NSString *top = NSFileProviderRootContainerItemIdentifier;
    NSArray *both = @[ @(NSFileProviderErrorNotAuthenticated), @(NSFileProviderErrorServerUnreachable) ];

    signalled = [NSMutableArray array];
    list(extension, top);
    check([[NSSet setWithArray:signalled] isEqualToSet:[NSSet setWithArray:both]] && signalled.count == 2,
          "trouble: whatever an earlier run left is cleared at the first success");
    changes(extension, @"mark-1");
    check(signalled.count == 2, "trouble: said once");
    fake_failure = 503;
    changes(extension, @"mark-1");
    check(signalled.count == 2, "trouble: not while it lasts");
    changes(extension, @"mark-1");
    check(signalled.count == 3 && signalled.lastObject.integerValue == NSFileProviderErrorServerUnreachable,
          "trouble: said once more when it is over");
}

/*
 * main — fill the drive and run the tests.
 */
int
main(void)
{
    @autoreleasepool {
        fake_session *session = [[fake_session alloc] init];
        drive_client *client = fake_google_client(session);
        provider_extension *extension;

        check_sandbox();
        session.signed_in = YES;
        fake_file(@"root", @"My Drive", drive_folder_type, nil, nil)[@"id"] = @"top";
        fake_file(@"top", @"My Drive", drive_folder_type, nil, nil);
        fake_file(@"a", @"a.txt", @"text/plain", @"top", @"hello");
        fake_file(@"b", @"b.txt", @"text/plain", @"top", @"there");
        fake_file(@"photos", @"Photos", drive_folder_type, @"top", nil);
        fake_file(@"plan", @"Plan", @"application/vnd.google-apps.document", @"top", nil);
        fake_file(@"sea", @"sea.jpg", @"image/jpeg", @"photos", @"waves");
        fake_file(@"loose", @"shared.txt", @"text/plain", nil, @"theirs");

        extension = extension_for(@"rw_root", client);
        test_reading(extension);
        test_changing(extension);
        test_read_only(extension_for(@"ro_root", client));
        test_following(extension);
        test_package(extension);
        test_twice(extension);
        test_trouble(client);
        session.signed_in = NO;
        check(list(extension_for(@"ro_root", client), NSFileProviderRootContainerItemIdentifier).error.code ==
              NSFileProviderErrorNotAuthenticated, "signed out: macOS is told so");
    }
    return check_result();
}
