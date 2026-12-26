/*
 * folder_cache.m — what folders hold, kept for a moment and read ahead.
 */
#import "folder_cache.h"

#import "package.h"

static const NSTimeInterval listing_life = 90;
static const NSUInteger listings_max = 4000;
static const NSUInteger ahead_max = 3;          /* read ahead at once             */
static const NSUInteger waiting_max = 200;      /* and waiting; the rest are not  */

/* A folder's files, and when they were asked for. */
@interface folder_listing : NSObject {
@public
    NSArray<drive_file *> *_files;
    NSDate *_read;
}
@end

@implementation folder_listing
@end

@implementation folder_cache {
    drive_client *_client;
    NSString *_shared_drive;
    dispatch_queue_t _queue;                                    /* serial: all below is on it      */
    NSCache<NSString *, folder_listing *> *_listings;
    NSMutableOrderedSet<NSString *> *_waiting;                  /* folders to read ahead           */
    NSUInteger _reading;                                        /* how many are being read ahead   */
    NSUInteger _generation;                                     /* counts forget                   */
}

/*
 * init_with_client:shared_drive: — see folder_cache.h.
 */
- (instancetype)
init_with_client:(drive_client *)client shared_drive:(NSString *)shared_drive
{
    self = [super init];
    if (self == nil) {
        return nil;
    }
    _client = client;
    _shared_drive = [shared_drive copy];
    _queue = dispatch_queue_create("io.camb.hermit.drives.folders", DISPATCH_QUEUE_SERIAL);
    _listings = [[NSCache alloc] init];
    _listings.countLimit = listings_max;
    _waiting = [NSMutableOrderedSet orderedSet];
    return self;
}

/*
 * known: — a folder's listing, if there is a recent one.  On _queue.
 *
 * Inputs:
 *   folder — the folder's id
 *
 * Output: the files, or nil.
 */
- (NSArray<drive_file *> *)
known:(NSString *)folder
{
    folder_listing *listing = [_listings objectForKey:folder];

    return listing != nil && -listing->_read.timeIntervalSinceNow < listing_life ? listing->_files : nil;
}

/*
 * read:each:done: — ask Google for a folder and keep the answer, unless
 * something changed while it was on its way.  On _queue.
 *
 * Inputs:
 *   folder — the folder's id
 *   each   — called with each page; may be nil
 *   done   — called on _queue at the end, with the files or an error
 */
- (void)
read:(NSString *)folder each:(void (^)(NSArray<drive_file *> *files))each done:(drive_files_handler)done
{
    folder_listing *listing = [[folder_listing alloc] init];
    NSUInteger generation = _generation;

    listing->_read = [NSDate date];
    [_client list_folder:folder shared_drive:_shared_drive each:each done:^(NSArray<drive_file *> *files,
                                                                            NSError *error) {
        dispatch_async(self->_queue, ^{
            if (error == nil && generation == self->_generation) {
                listing->_files = files;
                [self->_listings setObject:listing forKey:folder];
            }
            done(files, error);
        });
    }];
}

/*
 * list:each:done: — see folder_cache.h.
 */
- (void)
list:(NSString *)folder each:(void (^)(NSArray<drive_file *> *files))each done:(void (^)(NSError *error))done
{
    dispatch_async(_queue, ^{
        NSArray<drive_file *> *known = [self known:folder];

        if (known != nil) {
            each(known);
            done(nil);
            [self read_ahead:known];
            return;
        }
        [self read:folder each:each done:^(NSArray<drive_file *> *files, NSError *error) {
            done(error);
            [self read_ahead:files];
        }];
    });
}

/*
 * read_ahead: — have the folders among some files read.  On _queue.
 *
 * Inputs:
 *   files — the files; may be nil
 */
- (void)
read_ahead:(NSArray<drive_file *> *)files
{
    for (drive_file *file in files) {
        if (file.is_folder && !package_is(file) && _waiting.count < waiting_max && [self known:file.ident] == nil) {
            [_waiting addObject:file.ident];
        }
    }
    [self read_next];
}

/*
 * read_next — read waiting folders, a few at once.  On _queue.  One that
 * fails is left: it is asked for again when it is opened.
 */
- (void)
read_next
{
    while (_reading < ahead_max && _waiting.count > 0) {
        NSString *folder = _waiting.firstObject;

        [_waiting removeObjectAtIndex:0];
        _reading++;
        [self read:folder each:nil done:^(NSArray<drive_file *> *files, NSError *error) {
            self->_reading--;
            [self read_next];
        }];
    }
}

/*
 * forget — see folder_cache.h.
 */
- (void)
forget
{
    dispatch_async(_queue, ^{
        self->_generation++;
        [self->_listings removeAllObjects];
    });
}

@end
