/*
 * claude_paths.h — where Claude Code keeps things, and reading its JSON.
 */
#import <Foundation/Foundation.h>

/* The two paths under the home folder that hold everything Claude Code
 * loads, relative to it: ".claude.json" and ".claude". */
extern NSString *const claude_config_file;
extern NSString *const claude_config_dir;

/*
 * claude_path — a path inside ~/.claude.
 *
 * Inputs:
 *   relative — the path from there, e.g. @"projects"
 *
 * Output: the absolute path.
 */
NSString *claude_path(NSString *relative);

/*
 * claude_project_name — the name of the folder in ~/.claude/projects that
 * holds a working folder's sessions: its path with everything but ASCII
 * letters and digits made "-".
 *
 * Inputs:
 *   folder — the working folder's path
 *
 * Output: the name.
 */
NSString *claude_project_name(NSString *folder);

/*
 * claude_project_dirs — the folders in ~/.claude/projects.
 *
 * Output: their absolute paths.
 */
NSArray<NSString *> *claude_project_dirs(void);

/*
 * claude_transcript_path — a session's transcript.
 *
 * Inputs:
 *   session_id — the session
 *   folder     — the working folder it was started in, looked under first
 *
 * Output: the path, or nil if there is none.
 */
NSString *claude_transcript_path(NSString *session_id, NSString *folder);

/*
 * claude_json_object — parse JSON that should be an object.
 *
 * Inputs:
 *   data — the text; may be nil
 *
 * Output: the object, or nil for anything else.
 */
NSDictionary *claude_json_object(NSData *data);

/*
 * claude_string, claude_dictionary, claude_array, claude_number — a value of
 * an object, if it is there and of the type expected.  The files belong to
 * another program, whose next version may put anything there.
 *
 * Inputs:
 *   object — the object; may be nil
 *   key    — the value's key
 *
 * Output: the value, or nil (0 for a number).
 */
NSString *claude_string(NSDictionary *object, NSString *key);
NSDictionary *claude_dictionary(NSDictionary *object, NSString *key);
NSArray *claude_array(NSDictionary *object, NSString *key);
int64_t claude_number(NSDictionary *object, NSString *key);

/*
 * claude_time — when a record of a transcript was written.
 *
 * Inputs:
 *   record — the record; its "timestamp" is like "2026-12-27T14:05:09.123Z"
 *
 * Output: seconds since the epoch, or 0 if it does not say.
 */
int64_t claude_time(NSDictionary *record);

/*
 * claude_one_line — text on one line: runs of white space made one space.
 *
 * Inputs:
 *   text — the text; may be nil
 *
 * Output: the line; "" for none.
 */
NSString *claude_one_line(NSString *text);
