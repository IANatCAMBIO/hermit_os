/*
 * drive_file.m — what Google Drive says about one file or folder.
 */
#import "drive_file.h"

NSString *const drive_file_fields =
    @"id,name,mimeType,size,modifiedTime,createdTime,md5Checksum,thumbnailLink,parents,trashed,appProperties";
NSString *const drive_tags_field = @"appProperties";
NSString *const drive_folder_type = @"application/vnd.google-apps.folder";

static NSString *const google_type = @"application/vnd.google-apps.";

/*
 * text_in — a string of a JSON object.
 *
 * Inputs:
 *   json — the object
 *   key  — the key
 *
 * Output: the string, or nil if there is none.
 */
static NSString *
text_in(NSDictionary *json, NSString *key)
{
    NSString *text = json[key];

    return [text isKindOfClass:NSString.class] ? text : nil;
}

@implementation drive_file

/*
 * init_with_json: — see drive_file.h.  Google sends the size as a string.
 */
- (instancetype)
init_with_json:(NSDictionary *)json
{
    self = [super init];
    if (self == nil || ![json isKindOfClass:NSDictionary.class] || text_in(json, @"id") == nil ||
        text_in(json, @"name") == nil) {
        return nil;
    }
    _ident = [text_in(json, @"id") copy];
    _name = [text_in(json, @"name") copy];
    _type = [text_in(json, @"mimeType") ?: @"" copy];
    _size = text_in(json, @"size").longLongValue;
    _md5 = [text_in(json, @"md5Checksum") copy];
    _modified = [text_in(json, @"modifiedTime") copy];
    _created = [text_in(json, @"createdTime") copy];
    _thumbnail = [text_in(json, @"thumbnailLink") copy];
    _parents = [json[@"parents"] isKindOfClass:NSArray.class] ? [json[@"parents"] copy] : @[];
    _tags = [json[drive_tags_field] isKindOfClass:NSDictionary.class] ? [json[drive_tags_field] copy] : @{};
    _trashed = [json[@"trashed"] isEqual:@YES];
    return self;
}

/*
 * is_folder — see drive_file.h.
 */
- (BOOL)
is_folder
{
    return [self.type isEqualToString:drive_folder_type];
}

/*
 * is_document — see drive_file.h.
 */
- (BOOL)
is_document
{
    return [self.type hasPrefix:google_type] && !self.is_folder;
}

/*
 * web_address — see drive_file.h.
 */
- (NSString *)
web_address
{
    static NSDictionary<NSString *, NSString *> *editors;
    static dispatch_once_t once;
    NSString *editor;

    dispatch_once(&once, ^{
        editors = @{ @"document" : @"document", @"spreadsheet" : @"spreadsheets",
                     @"presentation" : @"presentation", @"drawing" : @"drawings" };
    });
    if (!self.is_document) {
        return nil;
    }
    editor = editors[[self.type substringFromIndex:google_type.length]];
    return editor != nil ? [NSString stringWithFormat:@"https://docs.google.com/%@/d/%@/edit", editor, self.ident]
                         : [@"https://drive.google.com/open?id=" stringByAppendingString:self.ident];
}

@end
