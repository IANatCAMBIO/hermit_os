/*
 * advice_test.m — asking Claude Code, with a stand-in for its command in the
 * test's own home folder: what it is told, and what is made of its answer.
 */
#import "advisor.h"

#include <sys/stat.h>

#include "fakes.h"

/* Writes down what it is given, and has an opinion on every item: the first
 * is a problem, the rest are fine; and some entries that make no sense. */
static NSString *const stand_in =
    @"#!/bin/sh\n"
     "printf '%s\\n' \"$@\" > \"$HOME/arguments\"\n"
     "cat > \"$HOME/question\"\n"
     "echo 'Here you are:'\n"
     "echo '[{\"i\":99,\"level\":\"fine\",\"note\":\"no such item\"},{\"i\":1,\"level\":\"splendid\",\"note\":\"no such level\"},'\n"
     "sed -n 's/.*\"i\":\\([0-9]*\\),\"item\".*/{\"i\":\\1,\"level\":\"fine\",\"note\":\"as it should be\"},/p' \"$HOME/question\"\n"
     "printf '%s\\n' '{\"i\":0,\"level\":\"problem\",\"note\":\"look\\nhere\"}]'\n";

/*
 * main — run the test.
 */
int
main(void)
{
    @autoreleasepool {
        NSString *bin = [NSHomeDirectory() stringByAppendingPathComponent:@".local/bin"];
        NSString *claude = [bin stringByAppendingPathComponent:@"claude"];
        NSString *own = [NSString stringWithFormat:@"file\t%@/.zshrc\t%@, mode 644, owner 501:20\n"
                                                    "file\t/private/var/at/tabs/%@\t%@, mode 600, owner 0:0\n"
                                                    "file\t/Library/LaunchDaemons\tfolder, mode 755, owner 0:0\n",
                                                   NSHomeDirectory(), [@"" stringByPaddingToLength:64 withString:@"ab" startingAtIndex:0],
                                                   NSUserName(), [@"" stringByPaddingToLength:64 withString:@"cd" startingAtIndex:0]];
        NSArray<finding *> *findings = baseline_findings(nil, [own stringByAppendingString:calm_records]);
        NSArray<finding *> *later = baseline_findings(nil, upset_records);
        advisor *asked = [[advisor alloc] init];
        __block NSString *problem = nil;
        __block BOOL over = NO;
        NSString *question, *arguments;

        [NSFileManager.defaultManager createDirectoryAtPath:bin withIntermediateDirectories:YES attributes:nil error:nil];
        [stand_in writeToFile:claude atomically:YES encoding:NSUTF8StringEncoding error:nil];
        chmod(claude.fileSystemRepresentation, 0755);

        [asked fill:findings];
        check(asked.judged == 0 && findings[0].advice == nil, "at first: no advice");
        [asked ask:findings stop:^BOOL{ return NO; } progress:^(NSUInteger judged) { } done:^(NSString *why) {
            problem = why;
            over = YES;
        }];
        check(check_pump(&over, 30) && problem == nil, "asking: answered in full");
        [asked fill:findings];
        check(asked.judged == findings.count && asked.flagged == 1, "answer: every finding, one to look at");
        check(findings[0].advice_level == advice_problem, "answer: which one");
        check_str(findings[0].advice, @"look here", @"answer: on one line");
        check(findings[1].advice_level == advice_fine, "answer: a level there is not is passed over");
        check_str(findings[2].advice, @"A folder that only root can change.", @"what is sure is not asked");

        question = [NSString stringWithContentsOfFile:[NSHomeDirectory() stringByAppendingPathComponent:@"question"]
                                             encoding:NSUTF8StringEncoding error:nil];
        arguments = [NSString stringWithContentsOfFile:[NSHomeDirectory() stringByAppendingPathComponent:@"arguments"]
                                              encoding:NSUTF8StringEncoding error:nil];
        check([question containsString:@"~/.zshrc"] && [question containsString:@"/private/var/at/tabs/<owner>"],
              "sent: the items");
        check(![question containsString:NSUserName()], "sent: not the user's name");
        check(![question containsString:@"abababab"] && ![question containsString:@"11111111"], "sent: no hashes");
        check([arguments containsString:@"--safe-mode\n--tools\n\n"], "the command: it is given no tools");

        [asked fill:later];
        for (finding *entry in later) {
            check([entry.name isEqualToString:@"Gatekeeper"] == (entry.advice != nil),
                  "later: advice holds for the value it was given on");
        }
    }
    return check_result();
}
