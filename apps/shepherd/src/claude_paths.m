/*
 * claude_paths.m — where Claude Code keeps things, and reading its JSON.
 */
#import "claude_paths.h"

#include <time.h>
#include <xlocale.h>

NSString *const claude_config_file = @".claude.json";
NSString *const claude_config_dir  = @".claude";

static NSString *const projects_dir = @"projects";

/*
 * claude_path — see claude_paths.h.
 */
NSString *
claude_path(NSString *relative)
{
    return [[NSHomeDirectory() stringByAppendingPathComponent:claude_config_dir]
               stringByAppendingPathComponent:relative];
}

/*
 * claude_project_name — see claude_paths.h.
 */
NSString *
claude_project_name(NSString *folder)
{
    NSMutableString *name = [folder mutableCopy];

    [name replaceOccurrencesOfString:@"[^A-Za-z0-9]" withString:@"-" options:NSRegularExpressionSearch
                               range:NSMakeRange(0, name.length)];
    return name;
}

/*
 * claude_project_dirs — see claude_paths.h.
 */
NSArray<NSString *> *
claude_project_dirs(void)
{
    NSString *root = claude_path(projects_dir);
    NSMutableArray<NSString *> *dirs = [NSMutableArray array];

    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:root error:NULL]) {
        BOOL is_dir = NO;
        NSString *path = [root stringByAppendingPathComponent:name];

        if ([NSFileManager.defaultManager fileExistsAtPath:path isDirectory:&is_dir] && is_dir) {
            [dirs addObject:path];
        }
    }
    return dirs;
}

/*
 * claude_transcript_path — see claude_paths.h.
 */
NSString *
claude_transcript_path(NSString *session_id, NSString *folder)
{
    NSString *file = [session_id stringByAppendingPathExtension:@"jsonl"];
    NSString *usual = [[claude_path(projects_dir) stringByAppendingPathComponent:claude_project_name(folder)]
                          stringByAppendingPathComponent:file];

    if ([NSFileManager.defaultManager fileExistsAtPath:usual]) {
        return usual;
    }
    for (NSString *dir in claude_project_dirs()) {
        NSString *path = [dir stringByAppendingPathComponent:file];

        if ([NSFileManager.defaultManager fileExistsAtPath:path]) {
            return path;
        }
    }
    return nil;
}

/*
 * claude_json_object — see claude_paths.h.
 */
NSDictionary *
claude_json_object(NSData *data)
{
    id value = data.length > 0 ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;

    return [value isKindOfClass:NSDictionary.class] ? value : nil;
}

/*
 * value_of — a value of an object, if it is of a class.
 *
 * Inputs:
 *   object — the object; may be nil
 *   key    — the value's key
 *   class  — the class
 *
 * Output: the value, or nil.
 */
static id
value_of(NSDictionary *object, NSString *key, Class class)
{
    id value = object[key];

    return [value isKindOfClass:class] ? value : nil;
}

/*
 * claude_string — see claude_paths.h.
 */
NSString *
claude_string(NSDictionary *object, NSString *key)
{
    return value_of(object, key, NSString.class);
}

/*
 * claude_dictionary — see claude_paths.h.
 */
NSDictionary *
claude_dictionary(NSDictionary *object, NSString *key)
{
    return value_of(object, key, NSDictionary.class);
}

/*
 * claude_array — see claude_paths.h.
 */
NSArray *
claude_array(NSDictionary *object, NSString *key)
{
    return value_of(object, key, NSArray.class);
}

/*
 * claude_number — see claude_paths.h.
 */
int64_t
claude_number(NSDictionary *object, NSString *key)
{
    return ((NSNumber *)value_of(object, key, NSNumber.class)).longLongValue;
}

/*
 * claude_time — see claude_paths.h.
 */
int64_t
claude_time(NSDictionary *record)
{
    NSString *text = claude_string(record, @"timestamp");
    struct tm parts = { 0 };

    if (text == nil || strptime_l(text.UTF8String, "%Y-%m-%dT%H:%M:%S", &parts, NULL) == NULL) {
        return 0;
    }
    return timegm(&parts);
}

/*
 * claude_one_line — see claude_paths.h.
 */
NSString *
claude_one_line(NSString *text)
{
    NSMutableArray<NSString *> *words = [NSMutableArray array];

    for (NSString *word in [text componentsSeparatedByCharactersInSet:
                               NSCharacterSet.whitespaceAndNewlineCharacterSet]) {
        if (word.length > 0) {
            [words addObject:word];
        }
    }
    return [words componentsJoinedByString:@" "];
}
