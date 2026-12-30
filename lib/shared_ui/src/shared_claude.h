/*
 * shared_claude.h — a question to Claude Code, the user's own `claude`
 * command, that it answers with a list (AppCleaner's orphans, Audit's
 * findings).
 *
 * It is given no tools, and none of the user's instructions, hooks or MCP
 * servers: it can read the question and answer, nothing else.  A question
 * often holds names that others chose, so an answer is an opinion to show
 * the user, never something to act on unasked.
 */
#import <Foundation/Foundation.h>

/*
 * shared_claude_ask — put a question to Claude Code.
 *
 * A failure is written up in ~/Library/Logs/<app>/claude-review.log, whose
 * path the error gives.
 *
 * Inputs:
 *   role        — the system prompt: who it is to be
 *   prompt      — the question, which asks for a JSON array and nothing else
 *   should_stop — polled on another thread; YES stops it.  May be nil
 *   error       — set to a message to show the user when there is no answer
 *
 * Output:
 *   the array, or nil on failure.  Takes from seconds to minutes: call it off
 *   the main thread.
 */
NSArray *shared_claude_ask(NSString *role, NSString *prompt, BOOL (^should_stop)(void), NSString **error);

/*
 * shared_claude_json_array — the JSON array in a model's reply, whatever is
 * around it, and as much of it as came if the reply was cut short.
 *
 * Inputs:
 *   answer — the reply; may be nil
 * Output:
 *   the array, or nil if there is none to be had.
 */
NSArray *shared_claude_json_array(NSString *answer);
