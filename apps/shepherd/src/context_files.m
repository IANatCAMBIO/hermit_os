/*
 * context_files.m — the files that tell Claude Code what to know.
 */
#import "context_files.h"

#import "claude_paths.h"
#import "shared_subprocess.h"

#include <sys/stat.h>

static NSString *const everywhere = @"All projects";
static const NSTimeInterval spotlight_limit = 20.0;

/* The kinds' names, by context_kind. */
static const struct {
    NSString * __unsafe_unretained one;
    NSString * __unsafe_unretained many;
} kind_names[context_kind_count] = {
    { @"Instructions", @"Instructions" },
    { @"Memory", @"Memory" },
    { @"Skill", @"Skills" },
    { @"Agent or command", @"Agents & Commands" },
    { @"Plan", @"Plans" },
    { @"Settings", @"Settings" },
};

/* Where files are, from a project's folder ... */
static const struct {
    NSString * __unsafe_unretained path;
    context_kind kind;
} project_files[] = {
    { @"CLAUDE.md", context_kind_instructions },
    { @"CLAUDE.local.md", context_kind_instructions },
    { @"AGENTS.md", context_kind_instructions },
    { @".mcp.json", context_kind_settings },
};

/* ... and from a .claude folder, a project's or the user's own. */
static const struct {
    NSString * __unsafe_unretained path;
    context_kind kind;
} config_files[] = {
    { @"CLAUDE.md", context_kind_instructions },
    { @"settings.json", context_kind_settings },
    { @"settings.local.json", context_kind_settings },
    { @"keybindings.json", context_kind_settings },
};
static const struct {
    NSString * __unsafe_unretained path;
    context_kind kind;
} config_dirs[] = {
    { @"rules", context_kind_instructions },
    { @"agents", context_kind_agent },
    { @"commands", context_kind_agent },
    { @"output-styles", context_kind_instructions },
    { @"plans", context_kind_plan },
};

@implementation context_file

/*
 * kind_text — see context_files.h.
 */
- (NSString *)
kind_text
{
    return context_kind_text(self.kind, NO);
}

/*
 * row_id — see context_files.h.
 */
- (NSString *)
row_id
{
    return self.path;
}

@end

/*
 * context_kind_text — see context_files.h.
 */
NSString *
context_kind_text(context_kind kind, BOOL plural)
{
    return plural ? kind_names[kind].many : kind_names[kind].one;
}

/*
 * add_file — note a file, if it is there and not noted yet.
 *
 * Inputs:
 *   found    — the files so far, by path
 *   path     — the file
 *   kind     — its kind
 *   name     — its name; nil for the file's own
 *   location — the project it is for
 */
static void
add_file(NSMutableDictionary<NSString *, context_file *> *found, NSString *path, context_kind kind,
         NSString *name, NSString *location)
{
    struct stat info;
    context_file *file;

    if (found[path] != nil || stat(path.fileSystemRepresentation, &info) != 0 || !S_ISREG(info.st_mode)) {
        return;
    }
    file = [[context_file alloc] init];
    file.path = path;
    file.kind = kind;
    file.name = name ?: path.lastPathComponent;
    file.location = location;
    file.modified = info.st_mtimespec.tv_sec;
    file.size = info.st_size;
    found[path] = file;
}

/*
 * add_markdown — note the Markdown files under a folder.
 *
 * Inputs:
 *   found, kind, location — add_file's
 *   dir                   — the folder; it need not exist
 */
static void
add_markdown(NSMutableDictionary<NSString *, context_file *> *found, NSString *dir, context_kind kind,
             NSString *location)
{
    for (NSString *file in [NSFileManager.defaultManager enumeratorAtPath:dir]) {
        if ([file.pathExtension.lowercaseString isEqualToString:@"md"]) {
            add_file(found, [dir stringByAppendingPathComponent:file], kind, file, location);
        }
    }
}

/*
 * add_config — note what a .claude folder holds.
 *
 * Inputs:
 *   found    — add_file's
 *   dir      — the folder; it need not exist
 *   location — the project it is for
 */
static void
add_config(NSMutableDictionary<NSString *, context_file *> *found, NSString *dir, NSString *location)
{
    NSString *skills = [dir stringByAppendingPathComponent:@"skills"];

    for (size_t i = 0; i < sizeof(config_files) / sizeof(config_files[0]); i++) {
        add_file(found, [dir stringByAppendingPathComponent:config_files[i].path], config_files[i].kind, nil, location);
    }
    for (size_t i = 0; i < sizeof(config_dirs) / sizeof(config_dirs[0]); i++) {
        add_markdown(found, [dir stringByAppendingPathComponent:config_dirs[i].path], config_dirs[i].kind, location);
    }
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:skills error:NULL]) {
        NSString *skill = [skills stringByAppendingPathComponent:name];

        add_file(found, [skill stringByAppendingPathComponent:@"SKILL.md"], context_kind_skill, name, location);
    }
}

/*
 * spotlight_instructions — the instructions files Spotlight knows of under
 * the home folder: those in folders Claude Code has not been started in.
 *
 * Output: their paths; empty if Spotlight is off.
 */
static NSArray<NSString *> *
spotlight_instructions(void)
{
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    NSString *answer;

    for (size_t i = 0; i < sizeof(project_files) / sizeof(project_files[0]); i++) {
        if (project_files[i].kind == context_kind_instructions) {
            [names addObject:[NSString stringWithFormat:@"kMDItemFSName == '%@'", project_files[i].path]];
        }
    }
    answer = shared_subprocess_run(@"/usr/bin/mdfind",
                                   @[ @"-0", @"-onlyin", NSHomeDirectory(), [names componentsJoinedByString:@" || "] ],
                                   nil, spotlight_limit, nil, NULL, NULL, NULL);
    return [answer componentsSeparatedByString:@"\0"] ?: @[];
}

/*
 * context_files_read — see context_files.h.
 */
NSArray<context_file *> *
context_files_read(NSArray<NSString *> *folders)
{
    NSMutableDictionary<NSString *, context_file *> *found = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSString *> *projects = [NSMutableDictionary dictionary];   /* folder by project name */
    NSString *home = NSHomeDirectory();
    NSDictionary *config = claude_json_object(
        [NSData dataWithContentsOfFile:[home stringByAppendingPathComponent:claude_config_file]]);

    for (NSString *folder in [claude_dictionary(config, @"projects").allKeys ?: @[]
                                 arrayByAddingObjectsFromArray:folders]) {
        if (folder.absolutePath) {
            projects[claude_project_name(folder)] = folder;
        }
    }

    /* The user's own first: the home folder is a project too, and a file
     * found twice keeps its first place. */
    add_config(found, [home stringByAppendingPathComponent:claude_config_dir], everywhere);
    for (NSString *folder in projects.allValues) {
        NSString *location = folder.stringByAbbreviatingWithTildeInPath;

        for (size_t i = 0; i < sizeof(project_files) / sizeof(project_files[0]); i++) {
            add_file(found, [folder stringByAppendingPathComponent:project_files[i].path], project_files[i].kind, nil,
                     location);
        }
        add_config(found, [folder stringByAppendingPathComponent:claude_config_dir], location);
    }
    for (NSString *dir in claude_project_dirs()) {
        NSString *project = dir.lastPathComponent;

        add_markdown(found, [dir stringByAppendingPathComponent:@"memory"], context_kind_memory,
                     projects[project].stringByAbbreviatingWithTildeInPath ?: project);
    }
    for (NSString *path in spotlight_instructions()) {
        if (path.length > 0) {
            add_file(found, path, context_kind_instructions, nil,
                     path.stringByDeletingLastPathComponent.stringByAbbreviatingWithTildeInPath);
        }
    }
    return found.allValues;
}

/*
 * context_file_modified — see context_files.h.
 */
NSDate *
context_file_modified(NSString *path)
{
    return [NSFileManager.defaultManager attributesOfItemAtPath:path.stringByResolvingSymlinksInPath
                                                          error:NULL].fileModificationDate;
}

/*
 * context_file_load — see context_files.h.  The date is read first: a change
 * between the two then looks like one made since, which is safe.
 */
NSString *
context_file_load(NSString *path, NSDate **modified, NSError **error)
{
    *modified = context_file_modified(path);
    return [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:error];
}

/*
 * context_file_save — see context_files.h.
 */
BOOL
context_file_save(NSString *path, NSString *text, NSError **error)
{
    NSFileManager *files = NSFileManager.defaultManager;
    NSString *target = path.stringByResolvingSymlinksInPath;
    NSNumber *mode = [files attributesOfItemAtPath:target error:error][NSFilePosixPermissions];
    NSString *part = [target stringByAppendingFormat:@".%@.part", NSUUID.UUID.UUIDString];

    if (mode == nil) {
        return NO;
    }
    if (![files createFileAtPath:part contents:[text dataUsingEncoding:NSUTF8StringEncoding]
                      attributes:@{ NSFilePosixPermissions : mode }]) {
        if (error != NULL) {
            *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnknownError userInfo:nil];
        }
        return NO;
    }
    if (![files replaceItemAtURL:[NSURL fileURLWithPath:target] withItemAtURL:[NSURL fileURLWithPath:part]
                  backupItemName:nil options:0 resultingItemURL:NULL error:error]) {
        [files removeItemAtPath:part error:NULL];
        return NO;
    }
    return YES;
}
