/*
 * provider_item.m — a file of Google Drive as macOS is told of it.
 */
#import "provider_item.h"

#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#import "package.h"

/* The kinds of Google document with a picture of their own. */
static const struct {
    NSString * __unsafe_unretained type;
    NSString * __unsafe_unretained icon;
} document_icons[] = {
    { @"application/vnd.google-apps.document", @"docs" },
    { @"application/vnd.google-apps.spreadsheet", @"sheets" },
    { @"application/vnd.google-apps.presentation", @"slides" },
    { @"application/vnd.google-apps.drawing", @"draw" },
    { @"application/vnd.google-apps.form", @"forms" },
};

/*
 * provider_local_name — see provider_item.h.
 */
NSString *
provider_local_name(NSString *name)
{
    return [name stringByReplacingOccurrencesOfString:@"/" withString:@":"];
}

/*
 * provider_drive_name — see provider_item.h.
 */
NSString *
provider_drive_name(NSString *name)
{
    return [name stringByReplacingOccurrencesOfString:@":" withString:@"/"];
}

/*
 * short_word — a short word made from a text, always the same one for it
 * (32-bit FNV-1a, in base 36).
 *
 * Inputs:
 *   text — the text
 *
 * Output: up to seven digits and small letters.
 */
static NSString *
short_word(NSString *text)
{
    static const char digits[] = "0123456789abcdefghijklmnopqrstuvwxyz";
    char word[8];
    size_t length = 0;
    uint32_t hash = 2166136261u;

    for (const char *byte = text.UTF8String; *byte != '\0'; byte++) {
        hash = (hash ^ (uint8_t)*byte) * 16777619u;
    }
    do {
        word[length++] = digits[hash % 36];
        hash /= 36;
    } while (hash > 0 && length < sizeof(word) - 1);
    word[length] = '\0';
    return @(word);
}

/*
 * parsed_date — a time as Google writes it, with or without fractions of a
 * second.
 *
 * Inputs:
 *   text — the RFC 3339 time, or nil
 *
 * Output: the time, or nil.
 */
static NSDate *
parsed_date(NSString *text)
{
    static NSISO8601DateFormatter *whole, *fractions;
    static dispatch_once_t once;

    dispatch_once(&once, ^{
        whole = [[NSISO8601DateFormatter alloc] init];
        fractions = [[NSISO8601DateFormatter alloc] init];
        fractions.formatOptions |= NSISO8601DateFormatWithFractionalSeconds;
    });
    return text == nil ? nil : [fractions dateFromString:text] ?: [whole dateFromString:text];
}

@implementation provider_item {
    NSString *_name;
    NSFileProviderItemIdentifier _parent;
    BOOL _writable;
}

/*
 * init_with_file:parent:writable: — see provider_item.h.
 */
- (instancetype)
init_with_file:(drive_file *)file parent:(NSFileProviderItemIdentifier)parent writable:(BOOL)writable
{
    self = [super init];
    if (self == nil) {
        return nil;
    }
    _file = file;
    _parent = [parent copy];
    _name = provider_local_name(file.name);
    /* The web location of a document is made here, so it cannot be changed. */
    _writable = writable && !file.is_document;
    if (file.is_document) {
        _name = [NSString stringWithFormat:@"%@ (%@).webloc", _name, short_word(file.ident)];
        _web_location = [NSPropertyListSerialization dataWithPropertyList:@{ @"URL" : file.web_address }
                                                                   format:NSPropertyListXMLFormat_v1_0 options:0
                                                                    error:NULL];
    }
    return self;
}

/*
 * init_root:writable: — see provider_item.h.
 */
- (instancetype)
init_root:(NSString *)name writable:(BOOL)writable
{
    self = [super init];
    if (self == nil) {
        return nil;
    }
    _name = [name copy];
    _parent = NSFileProviderRootContainerItemIdentifier;
    _writable = writable;
    return self;
}

/*
 * icon_name — see provider_item.h.
 */
- (NSString *)
icon_name
{
    for (size_t i = 0; i < sizeof(document_icons) / sizeof(document_icons[0]); i++) {
        if ([self.file.type isEqualToString:document_icons[i].type]) {
            return document_icons[i].icon;
        }
    }
    return nil;
}

/* ── NSFileProviderItem ─────────────────────────────────────────────────── */

/*
 * itemIdentifier — Google's id for the file.
 *
 * Output: the identifier.
 */
- (NSFileProviderItemIdentifier)
itemIdentifier
{
    return self.file.ident ?: NSFileProviderRootContainerItemIdentifier;
}

/*
 * parentItemIdentifier — the folder it is in.
 *
 * Output: the identifier.
 */
- (NSFileProviderItemIdentifier)
parentItemIdentifier
{
    return _parent;
}

/*
 * filename — its name on the Mac.
 *
 * Output: the name.
 */
- (NSString *)
filename
{
    return _name;
}

/*
 * contentType — its type, from the name as everywhere on the Mac.  Some
 * names stand for a package and for a plain file alike (".pages"), so what
 * it is decides which: macOS does not take one for the other.
 *
 * Output: the type.
 */
- (UTType *)
contentType
{
    if (package_is(self.file)) {
        return [UTType typeWithFilenameExtension:_name.pathExtension conformingToType:UTTypePackage] ?: UTTypePackage;
    }
    if (self.file == nil || self.file.is_folder) {
        return UTTypeFolder;
    }
    return [UTType typeWithFilenameExtension:_name.pathExtension conformingToType:UTTypeData] ?: UTTypeData;
}

/*
 * capabilities — what may be done with it.
 *
 * Output: the capabilities.
 */
- (NSFileProviderItemCapabilities)
capabilities
{
    NSFileProviderItemCapabilities all = NSFileProviderItemCapabilitiesAllowsReading;

    if (_writable) {
        all |= NSFileProviderItemCapabilitiesAllowsWriting | NSFileProviderItemCapabilitiesAllowsRenaming |
               NSFileProviderItemCapabilitiesAllowsReparenting | NSFileProviderItemCapabilitiesAllowsTrashing |
               NSFileProviderItemCapabilitiesAllowsDeleting;
    }
    return all;
}

/*
 * documentSize — the size it will have once downloaded.
 *
 * Output: the size, or nil for a folder.
 */
- (NSNumber *)
documentSize
{
    if (self.file == nil || self.file.is_folder) {
        return nil;
    }
    return self.web_location != nil ? @(self.web_location.length) : @(self.file.size);
}

/*
 * contentModificationDate — when it was last changed.
 *
 * Output: the date, or nil.
 */
- (NSDate *)
contentModificationDate
{
    return parsed_date(self.file.modified);
}

/*
 * creationDate — when it was made.
 *
 * Output: the date, or nil.
 */
- (NSDate *)
creationDate
{
    return parsed_date(self.file.created);
}

/*
 * contentPolicy — download a file when it is opened, and drop the download
 * when Google has a newer one.
 *
 * Output: the policy.
 */
- (NSFileProviderContentPolicy)
contentPolicy
{
    if (self.file == nil) {
        return NSFileProviderContentPolicyDownloadLazily;
    }
    return self.file.is_folder && !package_is(self.file)
               ? NSFileProviderContentPolicyInherited
               : NSFileProviderContentPolicyDownloadLazilyAndEvictOnRemoteUpdate;
}

/*
 * itemVersion — the bytes' version is their checksum where there is one, so
 * that a new date alone does not download them again.  A package's is in its
 * tag.
 *
 * Output: the version.
 */
- (NSFileProviderItemVersion *)
itemVersion
{
    NSString *metadata = self.file.modified ?: @"0";
    NSString *content = self.file.md5 ?: self.file.tags[package_tag] ?: metadata;

    return [[NSFileProviderItemVersion alloc] initWithContentVersion:[content dataUsingEncoding:NSUTF8StringEncoding]
                                                     metadataVersion:[metadata dataUsingEncoding:NSUTF8StringEncoding]];
}

@end
