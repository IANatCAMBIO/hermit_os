/*
 * checks.h — the checks of a security audit, each with why what it finds could
 * be a problem and how to fix it.  They only look.
 */
#import "issue.h"

/*
 * What a tool prints, standard output and errors together; nil if it cannot
 * be run or takes too long.  The tests answer for the tools.
 */
typedef NSString *(^checks_probe)(NSString *tool, NSArray<NSString *> *arguments);

/*
 * checks_tool — the real checks_probe.
 *
 * Output: it.
 */
checks_probe checks_tool(void);

/*
 * checks_protected_command — a command that prints the files that only root
 * can read, for checks_run.
 *
 * Inputs:
 *   findings — what the helper sees: which of them there are
 *
 * Output: the command, for /bin/sh.
 */
NSString *checks_protected_command(NSArray<finding *> *findings);

/*
 * checks_reads — whether the checks judge a finding by what is in the file:
 * then nobody has to guess about it by its name.
 *
 * Inputs:
 *   entry — the finding
 *
 * Output: YES if so.
 */
BOOL checks_reads(finding *entry);

/*
 * checks_run — look.  What cannot be looked at is told apart from what is as
 * it should be.  Runs programs and reads files: not on the main thread.
 *
 * Inputs:
 *   findings  — what the helper sees
 *   protected — what checks_protected_command printed; nil if the user would
 *               not have it run, and what could be in those files is an issue
 *   probe     — runs the tools
 *   unseen    — receives the row_ids, or how they begin up to a tab, of the
 *               issues that may be there but could not be looked for
 *
 * Output: the issues; those about a finding have its row_id.
 */
NSArray<issue *> *checks_run(NSArray<finding *> *findings, NSString *protected, checks_probe probe,
                             NSArray<NSString *> **unseen);
