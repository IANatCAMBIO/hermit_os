/*
 * drive_file.h — what Google Drive says about one file or folder.
 */
#import <Foundation/Foundation.h>

/* The fields asked of Google, as its API writes a list of them. */
extern NSString *const drive_file_fields;

/* The field of a file's tags, as `tags` below. */
extern NSString *const drive_tags_field;

/* The type of a folder. */
extern NSString *const drive_folder_type;

@interface drive_file : NSObject

@property (nonatomic, readonly, copy) NSString *ident;
@property (nonatomic, readonly, copy) NSString *name;
@property (nonatomic, readonly, copy) NSString *type;       /* the MIME type                         */
@property (nonatomic, readonly) int64_t size;               /* 0 for a folder or a Google document   */
@property (nonatomic, readonly, copy) NSString *md5;        /* nil for the same                      */
@property (nonatomic, readonly, copy) NSString *modified;   /* RFC 3339 times; nil if not given      */
@property (nonatomic, readonly, copy) NSString *created;
@property (nonatomic, readonly, copy) NSString *thumbnail;  /* an address good for some hours, or nil */
@property (nonatomic, readonly, copy) NSArray<NSString *> *parents; /* empty for one shared with the user */
@property (nonatomic, readonly) BOOL trashed;
/* What Drives noted at the file; only programs with the same client see it. */
@property (nonatomic, readonly, copy) NSDictionary<NSString *, NSString *> *tags;

@property (nonatomic, readonly) BOOL is_folder;

/* A Docs, Sheets or Slides document and the like, which has no bytes to
 * download, only a page on the web. */
@property (nonatomic, readonly) BOOL is_document;

/* That page's address; nil for anything else. */
@property (nonatomic, readonly) NSString *web_address;

/*
 * init_with_json: — a file from Google's answer.
 *
 * Inputs:
 *   json — the file's object
 *
 * Output: the file, or nil if that is not an object with an id and a name.
 */
- (instancetype)init_with_json:(NSDictionary *)json;

@end
