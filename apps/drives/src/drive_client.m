/*
 * drive_client.m — the Google Drive API.
 */
#import "drive_client.h"

NSErrorDomain const drive_error_domain = @"drive_error";
NSErrorUserInfoKey const drive_error_reason = @"drive_error_reason";

static NSString *const api_base = @"https://www.googleapis.com/drive/v3";
static NSString *const upload_base = @"https://www.googleapis.com/upload/drive/v3";

static const NSTimeInterval transfer_limit = 3600;      /* for the whole of a large file */
static const NSInteger connection_limit = 6;
enum { copy_chunk = 1 << 20 };

/*
 * address — an address of the API.
 *
 * Inputs:
 *   base  — api_base or upload_base
 *   path  — what follows it
 *   query — the parameters; every call also says it knows of shared drives
 *
 * Output: the address.
 */
static NSURL *
address(NSString *base, NSString *path, NSDictionary<NSString *, NSString *> *query)
{
    NSURLComponents *parts = [NSURLComponents componentsWithString:[base stringByAppendingString:path]];
    NSMutableArray<NSURLQueryItem *> *items = [NSMutableArray array];

    [items addObject:[NSURLQueryItem queryItemWithName:@"supportsAllDrives" value:@"true"]];
    for (NSString *name in query) {
        [items addObject:[NSURLQueryItem queryItemWithName:name value:query[name]]];
    }
    parts.queryItems = items;
    /* A plus sign is left as it is there, and Google reads it as a space. */
    parts.percentEncodedQuery = [parts.percentEncodedQuery stringByReplacingOccurrencesOfString:@"+" withString:@"%2B"];
    return parts.URL;
}

/*
 * file_path — a file's place in the API.
 *
 * Inputs:
 *   ident — its id
 *
 * Output: the path.
 */
static NSString *
file_path(NSString *ident)
{
    return [@"/files/" stringByAppendingString:ident];
}

/*
 * answer_error — what is wrong with an answer.
 *
 * Inputs:
 *   response — the answer
 *   body     — what came with it; may be nil
 *
 * Output: the error, or nil for a good answer.
 */
static NSError *
answer_error(NSURLResponse *response, NSData *body)
{
    NSInteger status = ((NSHTTPURLResponse *)response).statusCode;
    NSMutableDictionary *info = [NSMutableDictionary dictionary];
    NSDictionary *json, *error;
    NSString *reason = nil;

    if (status >= 200 && status < 300) {
        return nil;
    }
    json = body != nil ? [NSJSONSerialization JSONObjectWithData:body options:0 error:NULL] : nil;
    error = [json isKindOfClass:NSDictionary.class] ? json[@"error"] : nil;
    if ([error isKindOfClass:NSDictionary.class]) {
        NSDictionary *first = [error[@"errors"] isKindOfClass:NSArray.class] ? [error[@"errors"] firstObject] : nil;

        reason = [first isKindOfClass:NSDictionary.class] ? first[@"reason"] : nil;
        info[drive_error_reason] = reason;
        reason = error[@"message"] ?: reason;
    }
    info[NSLocalizedDescriptionKey] = [NSString stringWithFormat:@"Google Drive answered HTTP %ld%@%@", (long)status,
                                                                 reason != nil ? @": " : @"", reason ?: @""];
    return [NSError errorWithDomain:drive_error_domain code:status userInfo:info];
}

/*
 * temporary_file — a place for a file, not yet there.
 *
 * Output: its address.
 */
static NSURL *
temporary_file(void)
{
    return [NSFileManager.defaultManager.temporaryDirectory URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
}

/*
 * write_multipart — the body of an upload: what the file is, then its bytes.
 *
 * Inputs:
 *   values   — what the file is
 *   contents — the file with its bytes
 *   boundary — the line between the parts, which must not be in either
 *   error    — receives why it failed
 *
 * Output: a temporary file the caller owns, or nil.
 */
static NSURL *
write_multipart(NSDictionary *values, NSURL *contents, NSString *boundary, NSError **error)
{
    NSURL *body = temporary_file();
    NSFileHandle *from = [NSFileHandle fileHandleForReadingFromURL:contents error:error], *to;
    NSMutableData *head = [NSMutableData data];
    NSData *chunk;
    BOOL ok;

    if (from == nil || ![[NSData data] writeToURL:body options:0 error:error]) {
        return nil;
    }
    to = [NSFileHandle fileHandleForWritingToURL:body error:error];
    [head appendData:[[NSString stringWithFormat:@"--%@\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n",
                                                 boundary] dataUsingEncoding:NSUTF8StringEncoding]];
    [head appendData:[NSJSONSerialization dataWithJSONObject:values options:0 error:NULL]];
    [head appendData:[[NSString
        stringWithFormat:@"\r\n--%@\r\nContent-Type: application/octet-stream\r\n\r\n", boundary]
                         dataUsingEncoding:NSUTF8StringEncoding]];
    ok = to != nil && [to writeData:head error:error];
    do {
        @autoreleasepool {
            chunk = ok ? [from readDataUpToLength:copy_chunk error:error] : nil;
            ok = chunk != nil && [to writeData:chunk error:error];
        }
    } while (ok && chunk.length > 0);
    ok = ok && [to writeData:[[NSString stringWithFormat:@"\r\n--%@--\r\n", boundary]
                                 dataUsingEncoding:NSUTF8StringEncoding] error:error];
    [from closeAndReturnError:NULL];
    [to closeAndReturnError:NULL];
    if (!ok) {
        [NSFileManager.defaultManager removeItemAtURL:body error:NULL];
        return nil;
    }
    return body;
}

@implementation drive_client {
    NSURLSession *_connections;
    google_session *_session;
}

/*
 * shared — see drive_client.h.
 */
+ (drive_client *)
shared
{
    static drive_client *client;
    static dispatch_once_t once;

    dispatch_once(&once, ^{
        client = [[drive_client alloc] init_with_configuration:NSURLSessionConfiguration.defaultSessionConfiguration
                                                       session:google_session.shared];
    });
    return client;
}

/*
 * init_with_configuration:session: — see drive_client.h.
 */
- (instancetype)
init_with_configuration:(NSURLSessionConfiguration *)configuration session:(google_session *)session
{
    self = [super init];
    if (self == nil) {
        return nil;
    }
    configuration.timeoutIntervalForResource = transfer_limit;
    configuration.HTTPMaximumConnectionsPerHost = connection_limit;
    _connections = [NSURLSession sessionWithConfiguration:configuration];
    _session = session;
    return self;
}

/* ── Requests ───────────────────────────────────────────────────────────── */

/*
 * request_with — a request that carries the token.
 *
 * Inputs:
 *   method — its HTTP method
 *   url    — where to
 *   token  — the access token
 *
 * Output: the request.
 */
static NSMutableURLRequest *
request_with(NSString *method, NSURL *url, NSString *token)
{
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];

    request.HTTPMethod = method;
    [request setValue:[@"Bearer " stringByAppendingString:token] forHTTPHeaderField:@"Authorization"];
    return request;
}

/*
 * send:url:type:body:done: — ask something whose answer is a JSON object.
 *
 * Inputs:
 *   method — the HTTP method
 *   url    — where to
 *   type   — the body's type, or nil
 *   body   — the body: NSData, an NSURL of a file to send, or nil
 *   done   — called with the object, or an error
 */
- (void)
send:(NSString *)method url:(NSURL *)url type:(NSString *)type body:(id)body
done:(void (^)(NSDictionary *json, NSError *error))done
{
    [_session token:^(NSString *token, NSError *token_error) {
        void (^answered)(NSData *, NSURLResponse *, NSError *) = ^(NSData *data, NSURLResponse *response,
                                                                   NSError *error) {
            NSError *problem = error ?: answer_error(response, data);
            NSDictionary *json = problem == nil && data != nil
                                     ? [NSJSONSerialization JSONObjectWithData:data options:0 error:&problem] : nil;

            if (problem == nil && ![json isKindOfClass:NSDictionary.class]) {
                problem = [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorCannotParseResponse userInfo:nil];
            }
            done(problem == nil ? json : nil, problem);
        };
        NSMutableURLRequest *request;

        if (token == nil) {
            done(nil, token_error);
            return;
        }
        request = request_with(method, url, token);
        if (type != nil) {
            [request setValue:type forHTTPHeaderField:@"Content-Type"];
        }
        if ([body isKindOfClass:NSURL.class]) {
            [[self->_connections uploadTaskWithRequest:request fromFile:body completionHandler:answered] resume];
        } else {
            request.HTTPBody = body;
            [[self->_connections dataTaskWithRequest:request completionHandler:answered] resume];
        }
    }];
}

/*
 * send:url:type:body:file: — the same, for something whose answer is a file.
 *
 * Inputs:
 *   method, url, type, body — as above
 *   done                    — called with the file, or an error
 */
- (void)
send:(NSString *)method url:(NSURL *)url type:(NSString *)type body:(id)body file:(drive_file_handler)done
{
    [self send:method url:url type:type body:body done:^(NSDictionary *json, NSError *error) {
        drive_file *file = error == nil ? [[drive_file alloc] init_with_json:json] : nil;

        done(file, file != nil ? nil : error ?: [NSError errorWithDomain:NSURLErrorDomain
                                                                    code:NSURLErrorCannotParseResponse userInfo:nil]);
    }];
}

/*
 * collect:query:page:done: — ask for a list that comes in pages, one after
 * another.
 *
 * Inputs:
 *   path  — what to list
 *   query — the parameters
 *   page  — called with each page
 *   done  — called at the end with the last page, or an error
 */
- (void)
collect:(NSString *)path query:(NSDictionary<NSString *, NSString *> *)query
page:(void (^)(NSDictionary *json))page done:(void (^)(NSDictionary *last, NSError *error))done
{
    [self send:@"GET" url:address(api_base, path, query) type:nil body:nil done:^(NSDictionary *json, NSError *error) {
        NSString *next = json[@"nextPageToken"];

        if (error != nil) {
            done(nil, error);
            return;
        }
        page(json);
        if (next.length > 0) {
            NSMutableDictionary *further = [query mutableCopy];

            further[@"pageToken"] = next;
            [self collect:path query:further page:page done:done];
        } else {
            done(json, nil);
        }
    }];
}

/*
 * files_in — the files of a list.
 *
 * Inputs:
 *   list — the JSON array; may be nil
 *
 * Output: the files, without any that make no sense.
 */
static NSArray<drive_file *> *
files_in(NSArray *list)
{
    NSMutableArray<drive_file *> *files = [NSMutableArray array];

    for (NSDictionary *json in list) {
        drive_file *file = [[drive_file alloc] init_with_json:json];

        if (file != nil) {
            [files addObject:file];
        }
    }
    return files;
}

/* ── Looking ────────────────────────────────────────────────────────────── */

/*
 * shared_drives: — see drive_client.h.
 */
- (void)
shared_drives:(drive_files_handler)done
{
    NSMutableArray<drive_file *> *drives = [NSMutableArray array];

    [self collect:@"/drives" query:@{ @"fields" : @"nextPageToken,drives(id,name)", @"pageSize" : @"100" }
             page:^(NSDictionary *json) {
        [drives addObjectsFromArray:files_in(json[@"drives"])];
    } done:^(NSDictionary *last, NSError *error) {
        done(error == nil ? drives : nil, error);
    }];
}

/*
 * search:shared_drive:each:done: — the files a query finds.
 *
 * Inputs:
 *   query_text               — the query, in the API's language
 *   shared_drive, each, done — as for list_folder:
 */
- (void)
search:(NSString *)query_text shared_drive:(NSString *)shared_drive each:(void (^)(NSArray<drive_file *> *page))each
done:(drive_files_handler)done
{
    NSMutableArray<drive_file *> *files = [NSMutableArray array];
    NSMutableDictionary *query = [@{
        @"q" : query_text,
        @"fields" : [NSString stringWithFormat:@"nextPageToken,files(%@)", drive_file_fields],
        @"pageSize" : @"1000",
        @"orderBy" : @"folder,name",
        @"includeItemsFromAllDrives" : @"true",
    } mutableCopy];

    if (shared_drive != nil) {
        query[@"corpora"] = @"drive";
        query[@"driveId"] = shared_drive;
    }
    [self collect:@"/files" query:query page:^(NSDictionary *json) {
        NSArray<drive_file *> *page = files_in(json[@"files"]);

        [files addObjectsFromArray:page];
        if (each != nil) {
            each(page);
        }
    } done:^(NSDictionary *last, NSError *error) {
        done(error == nil ? files : nil, error);
    }];
}

/*
 * list_folder:shared_drive:each:done: — see drive_client.h.
 */
- (void)
list_folder:(NSString *)folder shared_drive:(NSString *)shared_drive each:(void (^)(NSArray<drive_file *> *page))each
done:(drive_files_handler)done
{
    [self search:[NSString stringWithFormat:@"'%@' in parents and trashed = false", folder] shared_drive:shared_drive
            each:each done:done];
}

/*
 * find_tagged:value:folder:shared_drive:done: — see drive_client.h.
 */
- (void)
find_tagged:(NSString *)tag value:(NSString *)value folder:(NSString *)folder shared_drive:(NSString *)shared_drive
done:(drive_file_handler)done
{
    NSString *query = [NSString stringWithFormat:@"'%@' in parents and trashed = false and "
                                                 @"appProperties has { key='%@' and value='%@' }", folder, tag, value];

    [self search:query shared_drive:shared_drive each:nil done:^(NSArray<drive_file *> *files, NSError *error) {
        done(files.firstObject, error);
    }];
}

/*
 * get_file:done: — see drive_client.h.
 */
- (void)
get_file:(NSString *)ident done:(drive_file_handler)done
{
    [self send:@"GET" url:address(api_base, file_path(ident), @{ @"fields" : drive_file_fields }) type:nil body:nil
          file:done];
}

/*
 * download:progress:done: — see drive_client.h.
 */
- (void)
download:(NSString *)ident progress:(NSProgress *)progress done:(void (^)(NSURL *file, NSError *error))done
{
    [_session token:^(NSString *token, NSError *token_error) {
        NSURLSessionDownloadTask *task;

        if (token == nil) {
            done(nil, token_error);
            return;
        }
        task = [self->_connections
            downloadTaskWithRequest:request_with(@"GET", address(api_base, file_path(ident), @{ @"alt" : @"media" }),
                                                 token)
                  completionHandler:^(NSURL *location, NSURLResponse *response, NSError *error) {
            NSURL *kept = temporary_file();
            /* A refusal's reason is in the file. */
            NSError *problem = error ?: answer_error(response, ((NSHTTPURLResponse *)response).statusCode >= 300
                                                                   ? [NSData dataWithContentsOfURL:location] : nil);

            if (problem == nil) {
                [NSFileManager.defaultManager moveItemAtURL:location toURL:kept error:&problem];
            }
            done(problem == nil ? kept : nil, problem);
        }];
        progress.totalUnitCount = 1;
        [progress addChild:task.progress withPendingUnitCount:1];
        [task resume];
    }];
}

/*
 * fetch_thumbnail:done: — see drive_client.h.
 */
- (void)
fetch_thumbnail:(NSString *)address done:(void (^)(NSData *picture))done
{
    NSURL *url = [NSURL URLWithString:address];

    [_session token:^(NSString *token, NSError *token_error) {
        if (token == nil || url == nil) {
            done(nil);
            return;
        }
        [[self->_connections dataTaskWithRequest:request_with(@"GET", url, token)
                               completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            done(error == nil && answer_error(response, nil) == nil && data.length > 0 ? data : nil);
        }] resume];
    }];
}

/* ── Changing ───────────────────────────────────────────────────────────── */

/*
 * send_json:url:values:done: — send values; the answer is a file.
 *
 * Inputs:
 *   method — the HTTP method
 *   url    — where to
 *   values — the values
 *   done   — called with the file, or an error
 */
- (void)
send_json:(NSString *)method url:(NSURL *)url values:(NSDictionary *)values done:(drive_file_handler)done
{
    [self send:method url:url type:@"application/json; charset=UTF-8"
          body:[NSJSONSerialization dataWithJSONObject:values options:0 error:NULL] file:done];
}

/*
 * create_folder:parent:tags:done: — see drive_client.h.
 */
- (void)
create_folder:(NSString *)name parent:(NSString *)parent tags:(NSDictionary<NSString *, NSString *> *)tags
done:(drive_file_handler)done
{
    [self send_json:@"POST" url:address(api_base, @"/files", @{ @"fields" : drive_file_fields })
             values:@{ @"name" : name, @"mimeType" : drive_folder_type, @"parents" : @[ parent ],
                       drive_tags_field : tags } done:done];
}

/*
 * upload:name:parent:tags:done: — see drive_client.h.
 */
- (void)
upload:(NSURL *)contents name:(NSString *)name parent:(NSString *)parent
tags:(NSDictionary<NSString *, NSString *> *)tags done:(drive_file_handler)done
{
    NSString *boundary = NSUUID.UUID.UUIDString;
    NSError *error = nil;
    NSURL *body = write_multipart(@{ @"name" : name, @"parents" : @[ parent ], drive_tags_field : tags }, contents,
                                  boundary, &error);

    if (body == nil) {
        done(nil, error);
        return;
    }
    [self send:@"POST"
           url:address(upload_base, @"/files", @{ @"uploadType" : @"multipart", @"fields" : drive_file_fields })
          type:[@"multipart/related; boundary=" stringByAppendingString:boundary]
          body:body
          file:^(drive_file *file, NSError *failure) {
        [NSFileManager.defaultManager removeItemAtURL:body error:NULL];
        done(file, failure);
    }];
}

/*
 * replace:contents:done: — see drive_client.h.
 */
- (void)
replace:(NSString *)ident contents:(NSURL *)contents done:(drive_file_handler)done
{
    [self send:@"PATCH"
           url:address(upload_base, file_path(ident), @{ @"uploadType" : @"media", @"fields" : drive_file_fields })
          type:@"application/octet-stream"
          body:contents
          file:done];
}

/*
 * change:values:add_parent:remove_parents:done: — see drive_client.h.
 */
- (void)
change:(NSString *)ident values:(NSDictionary *)values add_parent:(NSString *)parent
remove_parents:(NSArray<NSString *> *)parents done:(drive_file_handler)done
{
    NSMutableDictionary *query = [@{ @"fields" : drive_file_fields } mutableCopy];

    query[@"addParents"] = parent;
    if (parents.count > 0) {
        query[@"removeParents"] = [parents componentsJoinedByString:@","];
    }
    [self send_json:@"PATCH" url:address(api_base, file_path(ident), query) values:values done:done];
}

/* ── Following changes ──────────────────────────────────────────────────── */

/*
 * change_mark:done: — see drive_client.h.
 */
- (void)
change_mark:(NSString *)shared_drive done:(void (^)(NSString *mark, NSError *error))done
{
    NSDictionary *query = shared_drive != nil ? @{ @"driveId" : shared_drive } : @{};

    [self send:@"GET" url:address(api_base, @"/changes/startPageToken", query) type:nil body:nil
          done:^(NSDictionary *json, NSError *error) {
        done(json[@"startPageToken"], error);
    }];
}

/*
 * changes_since:shared_drive:done: — see drive_client.h.
 */
- (void)
changes_since:(NSString *)mark shared_drive:(NSString *)shared_drive
done:(void (^)(NSArray<drive_file *> *changed, NSArray<NSString *> *gone, NSString *next, NSError *error))done
{
    NSMutableArray<drive_file *> *changed = [NSMutableArray array];
    NSMutableArray<NSString *> *gone = [NSMutableArray array];
    NSMutableDictionary *query = [@{
        @"pageToken" : mark,
        @"pageSize" : @"200",
        @"fields" : [NSString stringWithFormat:@"newStartPageToken,nextPageToken,changes(fileId,removed,file(%@))",
                                               drive_file_fields],
    } mutableCopy];

    if (shared_drive != nil) {
        query[@"driveId"] = shared_drive;
        query[@"includeItemsFromAllDrives"] = @"true";
    }
    [self collect:@"/changes" query:query page:^(NSDictionary *json) {
        for (NSDictionary *change in json[@"changes"]) {
            drive_file *file = [[drive_file alloc] init_with_json:change[@"file"]];

            if (file != nil && !file.trashed && ![change[@"removed"] isEqual:@YES]) {
                [changed addObject:file];
            } else if (change[@"fileId"] != nil) {
                [gone addObject:change[@"fileId"]];
            }
        }
    } done:^(NSDictionary *last, NSError *error) {
        done(changed, gone, last[@"newStartPageToken"], error);
    }];
}

@end
