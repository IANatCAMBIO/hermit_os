/*
 * context_files.h — the files that tell Claude Code what to know and how to
 * work: instructions, memory, skills, agents, commands, plans and settings,
 * for every project and for one.
 */
#import <Foundation/Foundation.h>

/* What a file is for.  The sidebar has a row for each. */
typedef NS_ENUM(NSInteger, context_kind) {
    context_kind_instructions,  /* CLAUDE.md, CLAUDE.local.md, AGENTS.md, rules */
    context_kind_memory,        /* what Claude noted for itself about a project */
    context_kind_skill,
    context_kind_agent,         /* agents and slash commands                    */
    context_kind_plan,
    context_kind_settings,      /* settings.json, settings.local.json, .mcp.json */
    context_kind_count,
};

@interface context_file : NSObject
@property (nonatomic, copy) NSString *path;
@property (nonatomic, copy) NSString *name;        /* the file's name, or its skill's          */
@property (nonatomic, copy) NSString *location;    /* the project it is for, or "All projects" */
@property (nonatomic) context_kind kind;
@property (nonatomic, readonly) NSString *kind_text;
@property (nonatomic) int64_t modified;            /* seconds since the epoch                  */
@property (nonatomic) int64_t size;
@property (nonatomic, readonly) NSString *row_id;  /* the path                                 */
@end

/*
 * context_kind_text — a kind's name.
 *
 * Inputs:
 *   kind   — the kind
 *   plural — YES for the sidebar's ("Skills"), NO for a file's ("Skill")
 *
 * Output: the name.
 */
NSString *context_kind_text(context_kind kind, BOOL plural);

/*
 * context_files_read — find every context file: in ~/.claude, in each project
 * Claude Code has been used in, and wherever Spotlight knows of an
 * instructions file.  Slow enough to be called off the main thread.
 *
 * Inputs:
 *   folders — the folders of the sessions known
 *
 * Output: the files, unordered, each once.
 */
NSArray<context_file *> *context_files_read(NSArray<NSString *> *folders);

/*
 * context_file_load — a file's text.
 *
 * Inputs:
 *   path     — the file
 *   modified — receives when it was last changed, for context_file_save
 *   error    — set on failure; may be NULL
 *
 * Output: the text, or nil if it cannot be read or is not UTF-8 text.
 */
NSString *context_file_load(NSString *path, NSDate **modified, NSError **error);

/*
 * context_file_modified — when a file was last changed; a link's target.
 *
 * Inputs:
 *   path — the file
 *
 * Output: the date, or nil if it is gone.
 */
NSDate *context_file_modified(NSString *path);

/*
 * context_file_save — replace a file's text in one step, keeping its
 * permissions; a link keeps pointing where it does and its target changes.
 *
 * Inputs:
 *   path  — the file
 *   text  — the text
 *   error — set on failure; may be NULL
 *
 * Output: YES on success.
 */
BOOL context_file_save(NSString *path, NSString *text, NSError **error);
