/*
 * transcript_lines.m — follows a transcript.
 */
#import "transcript_lines.h"

#import "claude_paths.h"

#include <fcntl.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static const size_t read_block = 4u << 20;

/*
 * transcript_timed_types — see transcript_lines.h.
 */
NSArray<NSString *> *
transcript_timed_types(void)
{
    return @[ @"assistant", @"user" ];
}

@implementation transcript_lines {
    NSString *_path;
    NSArray<NSString *> *_types;
    NSArray<NSData *> *_marks;      /* how a record of each type shows in its line */
    off_t _offset;                  /* the start of the first line not read yet    */
}

/*
 * init_with_path:types: — see transcript_lines.h.
 */
- (instancetype)
init_with_path:(NSString *)path types:(NSArray<NSString *> *)types
{
    NSMutableArray<NSData *> *marks = [NSMutableArray array];

    self = [super init];
    if (self != nil) {
        for (NSString *type in types) {
            [marks addObject:[[NSString stringWithFormat:@"\"type\":\"%@\"", type]
                                 dataUsingEncoding:NSUTF8StringEncoding]];
        }
        _path = [path copy];
        _types = [types copy];
        _marks = marks;
    }
    return self;
}

/*
 * read:restarted: — see transcript_lines.h.
 */
- (void)
read:(void (^)(NSDictionary *))each restarted:(void (^)(void))restarted
{
    int file = open(_path.fileSystemRepresentation, O_RDONLY | O_CLOEXEC);
    struct stat info;
    NSMutableData *held;            /* from _offset on */

    if (file < 0) {
        return;
    }
    if (fstat(file, &info) != 0 || info.st_size == _offset) {
        close(file);
        return;
    }
    if (info.st_size < _offset) {
        _offset = 0;
        if (restarted != nil) {
            restarted();
        }
    }
    held = [NSMutableData data];
    for (;;) {
        NSUInteger have = held.length;
        ssize_t got;

        held.length = have + read_block;
        got = pread(file, (char *)held.mutableBytes + have, read_block, _offset + (off_t)have);
        held.length = have + (got > 0 ? (NSUInteger)got : 0);
        if (got <= 0) {
            break;
        }
        @autoreleasepool {
            size_t used = [self take:held each:each];

            _offset += (off_t)used;
            [held replaceBytesInRange:NSMakeRange(0, used) withBytes:NULL length:0];
        }
    }
    close(file);
}

/*
 * take:each: — hand on the whole lines at the start of some text.
 *
 * Inputs:
 *   text — the text, starting at the start of a line
 *   each — read:restarted:'s
 *
 * Output: how many bytes they were; what follows is a line still being
 *         written.
 */
- (size_t)
take:(NSData *)text each:(void (^)(NSDictionary *))each
{
    const char *start = text.bytes, *line = start, *end = start + text.length, *stop;

    while (line < end && (stop = memchr(line, '\n', (size_t)(end - line))) != NULL) {
        size_t length = (size_t)(stop - line);

        for (NSData *mark in _marks) {
            if (memmem(line, length, mark.bytes, mark.length) != NULL) {
                NSDictionary *record = claude_json_object([NSData dataWithBytesNoCopy:(void *)line length:length
                                                                         freeWhenDone:NO]);
                NSString *type = claude_string(record, @"type");

                /* The mark may have been deeper in the line. */
                if (type != nil && [_types containsObject:type]) {
                    each(record);
                }
                break;
            }
        }
        line = stop + 1;
    }
    return (size_t)(line - start);
}

@end
