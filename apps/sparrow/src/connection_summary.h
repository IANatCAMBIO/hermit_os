/*
 * connection_summary.h — asking Claude, through the user's own Claude Code,
 * what a connection is most likely for.  That sends the facts below to
 * Anthropic, so it is only done when the user asks for it.
 */
#import "connection_list.h"

/*
 * connection_facts — what Claude is told: the program, where it connects and
 * how much has moved.  This Mac's name and address are left out, and the
 * user's name in the program's path.
 *
 * Inputs:
 *   connection — the connection
 *
 * Output:
 *   a line for each fact.
 */
NSString *connection_facts(connection *connection);

/*
 * connection_summarize — ask about a connection.
 *
 * Inputs:
 *   facts — connection_facts
 *   done  — called on the main thread with the summary, or with nil and why
 *           there is none
 */
void connection_summarize(NSString *facts, void (^done)(NSString *summary, NSString *problem));
