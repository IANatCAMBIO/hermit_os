/*
 * transcript_test.m — reading transcripts, the instances' registry, the
 * session history and the context files, all made up in a scratch home folder.
 */
#import "claude_paths.h"
#import "context_files.h"
#import "day_tokens.h"
#import "instances.h"
#import "session_history.h"
#import "terminal.h"
#import "transcript_reader.h"
#import "usage_monitor.h"
#import "work_time.h"

#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#include "check.h"
#include "processes.h"

static NSString *const session = @"11111111-2222-3333-4444-555555555555";

/*
 * append — add text to the end of a file.
 *
 * Inputs:
 *   path — the file
 *   text — the text
 */
static void
append(NSString *path, NSString *text)
{
    NSFileHandle *file = [NSFileHandle fileHandleForWritingAtPath:path];

    [file seekToEndOfFile];
    [file writeData:[text dataUsingEncoding:NSUTF8StringEncoding]];
    [file closeFile];
}

/*
 * answer — a line of an assistant's message.
 *
 * Inputs:
 *   ident  — the message's id
 *   output — its output tokens so far
 *   block  — its one content block, as JSON
 *
 * Output: the line.
 */
static NSString *
answer(NSString *ident, int output, NSString *block)
{
    return [NSString stringWithFormat:@"{\"isSidechain\":false,\"type\":\"assistant\",\"message\":{\"id\":\"%@\","
        "\"model\":\"claude-opus-5-6\",\"usage\":{\"input_tokens\":10,\"output_tokens\":%d,"
        "\"cache_creation_input_tokens\":100,\"cache_read_input_tokens\":1000},\"content\":[%@]}}\n",
        ident, output, block];
}

/*
 * test_reader — tokens and activity, as a transcript grows.
 */
static void
test_reader(void)
{
    NSString *path = check_write(@"reader.jsonl", @"{\"type\":\"mode\",\"mode\":\"normal\"}\n");
    transcript_reader *reader = [[transcript_reader alloc] init_with_path:path];
    NSString *line;

    [reader update];
    check(reader.context_tokens == 0 && reader.model == nil, "reader: nothing answered yet");

    append(path, answer(@"m1", 5, @"{\"type\":\"thinking\"}"));
    append(path, answer(@"m1", 5, @"{\"type\":\"tool_use\",\"id\":\"t1\",\"name\":\"Read\","
                                   "\"input\":{\"file_path\":\"/a/b/main.m\"}}"));
    append(path, answer(@"m1", 50, @"{\"type\":\"tool_use\",\"id\":\"t2\",\"name\":\"Bash\","
                                    "\"input\":{\"command\":\"make\\n all\"}}"));
    [reader update];
    check(reader.context_tokens == 1160, "reader: the context is the last message's");
    check(reader.output_tokens == 50 && reader.input_tokens == 10 && reader.cache_write_tokens == 100,
          "reader: a message in several lines counts once");
    check_str(reader.model, @"claude-opus-5-6", @"reader: the model");
    check_str(reader.activity, @"Reading main.m (and 1 more)", @"reader: the calls under way");

    append(path, @"{\"type\":\"user\",\"message\":{\"content\":[{\"type\":\"tool_result\",\"tool_use_id\":\"t1\"}]}}\n");
    [reader update];
    check_str(reader.activity, @"Running: make all", @"reader: a result ends its call");

    line = answer(@"m2", 7, @"{\"type\":\"text\",\"text\":\"Done\"}");
    append(path, [line substringToIndex:60]);
    [reader update];
    check(reader.output_tokens == 50, "reader: half a line waits");
    append(path, [line substringFromIndex:60]);
    append(path, @"{\"type\":\"user\",\"message\":{\"content\":\"stop\"}}\n");
    [reader update];
    check(reader.output_tokens == 57, "reader: and is read once whole");
    check_str(reader.activity, @"Thinking", @"reader: a prompt ends the calls left open");

    append(path, answer(@"m3", 1, @"{\"type\":\"tool_use\",\"id\":\"t3\",\"name\":\"AskUserQuestion\",\"input\":{}}"));
    [reader update];
    check(reader.asks_user, "reader: a question waits for the user");

    append(path, @"{\"type\":\"assistant\",\"message\":7}\n{\"type\":\"assistant\"\nnot json \"type\":\"user\"\n");
    [reader update];
    check(reader.asks_user && reader.output_tokens == 58, "reader: nonsense changes nothing");

    [answer(@"m9", 3, @"{\"type\":\"text\"}") writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    [reader update];
    check(reader.output_tokens == 3 && !reader.asks_user, "reader: a shorter file is read afresh");
}

/*
 * used_on — the tokens used on a day, read now.
 *
 * Inputs:
 *   tokens — the days
 *   now    — a moment of today
 *   ago    — how many days before it
 *
 * Output: the number.
 */
static int64_t
used_on(day_tokens *tokens, NSDate *now, NSInteger ago)
{
    return usage_last_days([tokens read_on:now], now, ago + 1)[0].tokens;
}

/*
 * test_day — the tokens of a day, over sessions, subagents and copies.
 */
static void
test_day(void)
{
    NSDate *now = NSDate.date;
    NSISO8601DateFormatter *format = [[NSISO8601DateFormatter alloc] init];
    NSString *(^at)(NSTimeInterval, NSString *) = ^(NSTimeInterval ago, NSString *line) {
        NSString *time = [format stringFromDate:[now dateByAddingTimeInterval:-ago]];

        return [line stringByReplacingOccurrencesOfString:@"{\"isSidechain\":false,"
                    withString:[NSString stringWithFormat:@"{\"isSidechain\":true,\"timestamp\":\"%@.123Z\",",
                                                          [time substringToIndex:time.length - 1]]];
    };
    NSString *text = @"{\"type\":\"text\"}";
    NSString *path = check_write(@".claude/projects/day/s1.jsonl",
                                 [at(2 * 86400, answer(@"d0", 500, text)) stringByAppendingString:
                                     at(0, answer(@"d1", 5, text))]);
    NSString *kept = [NSHomeDirectory() stringByAppendingPathComponent:@"kept/usage.json"];
    day_tokens *tokens = [[day_tokens alloc] init_with_path:kept];

    check(used_on(tokens, now, 0) == 115, "day: today's, without the cache's or an earlier day's");
    append(path, at(0, answer(@"d1", 50, text)));
    check(used_on(tokens, now, 0) == 160, "day: a message in several lines counts once");
    check_write(@".claude/projects/day/s1/subagents/agent-1.jsonl", at(0, answer(@"d2", 90, text)));
    check(used_on(tokens, now, 0) == 360, "day: subagents count");
    append(path, at(0, answer(@"d3", 5, text)));
    check(usage_last_days([tokens read_on:now changed:@[]], now, 1)[0].tokens == 360, "day: told of no change, none");
    check(usage_last_days([tokens read_on:now changed:@[ path, @"/nonexistent.jsonl" ]], now, 1)[0].tokens == 475,
          "day: only what changed is read");
    check_write(@".claude/projects/other/s1.jsonl", at(0, answer(@"d1", 50, text)));
    check(used_on(tokens, now, 0) == 475, "day: a copied session does not count twice");
    check(used_on([[day_tokens alloc] init_with_path:kept], now, 0) == 475, "day: the same read afresh");
    check(used_on(tokens, [now dateByAddingTimeInterval:2 * 86400], 0) == 0, "day: another day starts from nothing");

    check(used_on(tokens, now, 2) == 610, "history: an earlier day's, from its transcript");
    check(used_on(tokens, now, 1) == 0, "history: a day without use");
    [NSFileManager.defaultManager removeItemAtPath:claude_path(@"projects/day") error:NULL];
    tokens = [[day_tokens alloc] init_with_path:kept];
    check(used_on(tokens, now, 2) == 610, "history: kept when the transcript is gone");
    check(used_on(tokens, now, 0) == 475, "history: today's does not go down either");
    check(usage_last_days([tokens read_on:now], now, 1)[0].first > 0, "history: its time is kept too");
    [[NSString stringWithFormat:@"{\"%@\": 7}", usage_last_days(@[], now, 1)[0].row_id]
        writeToFile:kept atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    check(usage_last_days([[[day_tokens alloc] init_with_path:kept] read_on:now], now, 1)[0].first > 0,
          "history: a file from before the times is given them");
    [@"not json" writeToFile:kept atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    check(used_on([[day_tokens alloc] init_with_path:kept], now, 0) == 160,
          "history: a file that cannot be read is counted afresh");
}

/*
 * test_monitor — a change to a transcript is counted without being asked for.
 */
static void
test_monitor(void)
{
    NSISO8601DateFormatter *format = [[NSISO8601DateFormatter alloc] init];
    NSString *line = [answer(@"m1", 40, @"{\"type\":\"text\"}")
        stringByReplacingOccurrencesOfString:@"{\"isSidechain\":false,"
                                  withString:[NSString stringWithFormat:@"{\"timestamp\":\"%@\",",
                                                                        [format stringFromDate:NSDate.date]]];
    NSString *path = check_write(@".claude/projects/watched/s1.jsonl", @"");
    __block int64_t today = -1;
    int64_t before;
    usage_monitor *monitor = [[usage_monitor alloc] init_with_read:^(NSArray<usage_day *> *days) {
        today = usage_last_days(days, NSDate.date, 1)[0].tokens;
    }];

    check(check_wait(^bool { return today >= 0; }, 10), "monitor: counted at the start");
    before = today;
    append(path, line);
    check(check_wait(^bool { return today == before + 150; }, 20), "monitor: a line added is counted");
    check_write(@".claude/projects/watched/s1/subagents/agent-1.jsonl",
                [line stringByReplacingOccurrencesOfString:@"m1" withString:@"m2"]);
    check(check_wait(^bool { return today == before + 300; }, 20), "monitor: and a new transcript");
    check(monitor != nil, "monitor: there all along");
}

/*
 * test_work_time — moments in any order, breaks, and lengths in words.
 */
static void
test_work_time(void)
{
    /* Two stretches, 1000 to 1500 and 5000 to 5060, with a repeat. */
    static const int64_t moments[] = { 1000, 5060, 1500, 5000, 1250, 1250 };
    work_time *time = [[work_time alloc] init];

    check(time.first == 0 && time.last == 0 && time.active == 0, "time: nothing yet");
    for (size_t i = 0; i < sizeof(moments) / sizeof(moments[0]); i++) {
        [time add:moments[i]];
    }
    check(time.first == 1000 && time.last == 5060, "time: from the first to the last, in any order");
    check(time.active == 560, "time: without the break");
    check_str(time_text(59), @"< 1 min", @"time: hardly any");
    check_str(time_text(3 * 3600 + 5 * 60), @"3 h 5 min", @"time: hours");
    check_str(time_text(2 * 86400 + 4 * 3600), @"2 d 4 h", @"time: days");
}

/*
 * test_words — tool calls in words.
 */
static void
test_words(void)
{
    check_str(transcript_tool_text(@"Bash", (@{ @"command" : @"ls", @"description" : @"List files" })),
              @"Running: List files", @"words: a command by its description");
    check_str(transcript_tool_text(@"Bash", @{}), @"Running", @"words: a call without its input");
    check_str(transcript_tool_text(@"mcp__jira__get_issue", nil), @"Using jira: get_issue", @"words: an MCP tool");
    check_str(transcript_tool_text(@"Novel", nil), @"Using Novel", @"words: a tool not known");
    check_str(transcript_tool_text(@"Read", (@{ @"file_path" : @7 })), @"Reading", @"words: input of another type");
    check_str(token_text(950), @"950", @"tokens: few");
    check_str(token_text(1000), @"1k", @"tokens: a thousand");
    check_str(token_text(1500), @"1.5k", @"tokens: one and a half");
    check_str(token_text(75814), @"75.8k", @"tokens: thousands");
    check_str(token_text(999949), @"999.9k", @"tokens: the last of the thousands");
    check_str(token_text(999999), @"1M", @"tokens: almost a million");
    check_str(token_text(1250000000), @"1.3B", @"tokens: billions");
}

/*
 * test_instances — the registry, with this process standing in for an
 * instance.
 */
static void
test_instances(void)
{
    NSString *folder = [NSHomeDirectory() stringByAppendingPathComponent:@"work"];
    instance_monitor *monitor = [[instance_monitor alloc] init];
    NSString *entry = @"{\"pid\":%d,\"sessionId\":\"%@\",\"cwd\":\"%@\",\"procStart\":\"%s\",\"name\":\"Test\","
                       "\"status\":\"%@\",\"statusUpdatedAt\":%lld}";
    NSArray<instance_record *> *found;
    process_info_t self_info;
    char started[64];
    struct tm parts;

    check(process_read(getpid(), &self_info), "processes: this one");
    gmtime_r(&self_info.started, &parts);
    strftime(started, sizeof(started), "%a %b %e %H:%M:%S %Y", &parts);
    check_write([NSString stringWithFormat:@".claude/projects/%@/%@.jsonl", claude_project_name(folder), session],
                answer(@"m1", 5, @"{\"type\":\"text\"}"));

    check_write(@".claude/sessions/1.json", [NSString stringWithFormat:entry, getpid(), session, folder, started,
                                                                       @"busy", 0LL]);
    check_write(@".claude/sessions/2.json", [NSString stringWithFormat:entry, getpid(), session, folder,
                                             "Thu Jan  1 00:00:00 2026", @"busy", 0LL]);
    check_write(@".claude/sessions/3.json", @"[1]");
    found = [monitor read];
    if (check(found.count == 1, "instances: the live one, not one whose pid is another process's")) {
        check(found[0].state == instance_state_busy, "instances: busy");
        check_str(found[0].activity, @"Writing its reply", @"instances: with what");
        check(found[0].context_tokens == 1115 && found[0].used_tokens == 115, "instances: its tokens");
        check_str(found[0].name, @"Test", @"instances: its name");
    }
    check_write(@".claude/sessions/1.json", [NSString stringWithFormat:entry, getpid(), session, folder, started,
                                             @"idle", (long long)(time(NULL) - 125) * 1000]);
    found = [monitor read];
    check(found.firstObject.state == instance_state_idle, "instances: idle");
    check_str(found.firstObject.activity, @"Idle for 2 min", @"instances: since when");
    check_write(@".claude/sessions/1.json", [NSString stringWithFormat:entry, getpid(), session, folder, started,
                                                                       @"waiting", 0LL]);
    check([monitor read].firstObject.state == instance_state_waiting, "instances: any other state needs the user");
}

/*
 * test_sessions — titles, folders, and a session given another folder.
 */
static void
test_sessions(void)
{
    NSString *gone = @"/nonexistent/old_place", *moved = [NSHomeDirectory() stringByAppendingPathComponent:@"new place"];
    NSString *other = @"aaaaaaaa-0000-0000-0000-000000000000";
    NSString *text = [NSString stringWithFormat:
        @"{\"type\":\"user\",\"timestamp\":\"2026-12-01T10:00:00.000Z\",\"cwd\":\"%@/inner\",\"message\":{}}\n"
         "{\"type\":\"user\",\"timestamp\":\"2026-12-01T10:04:00.000Z\",\"cwd\":\"%@\",\"message\":{}}\n"
         "{\"type\":\"ai-title\",\"aiTitle\":\"First\"}\n{\"type\":\"last-prompt\",\"lastPrompt\":\"do it\"}\n"
         "{\"type\":\"ai-title\",\"aiTitle\":\"Second\\n title\"}\n", gone, gone];
    NSString *path = check_write([NSString stringWithFormat:@".claude/projects/%@/%@.jsonl",
                                                            claude_project_name(gone), other], text);
    NSPredicate *mine = [NSPredicate predicateWithFormat:@"session_id == %@", other];
    session_record *record = [session_history_read(nil) filteredArrayUsingPredicate:mine].firstObject;
    NSArray<session_record *> *again;
    NSError *error = nil;

    if (!check(record != nil, "sessions: found")) {
        return;
    }
    check_str(record.title, @"Second title", @"sessions: the latest title");
    check_str(record.folder, gone, @"sessions: the folder it was started in");
    check([session_history_read(@[ record ]) containsObject:record], "sessions: one not changed is not read again");

    check(record.active == 240 && record.span == 240, "sessions: how long it was worked on");
    append(path, @"{\"type\":\"user\",\"timestamp\":\"2026-12-01T12:00:00.000Z\",\"message\":{}}\n");
    append(path, @"{\"type\":\"custom-title\",\"customTitle\":\"Mine\"}\n{\"type\":\"ai-title\",\"aiTitle\":\"Third\"}\n");
    again = [session_history_read(@[ record ]) filteredArrayUsingPredicate:mine];
    check_str(again.firstObject.title, @"Mine", @"sessions: a name the user gave comes first");
    check(again.firstObject.active == 240 && again.firstObject.span == 7200, "sessions: a break is not active");

    check(session_adopt(again.firstObject, moved, &error), "sessions: given another folder");
    check([NSFileManager.defaultManager fileExistsAtPath:claude_transcript_path(other, moved)] &&
          [claude_transcript_path(other, moved) containsString:claude_project_name(moved)],
          "sessions: it is among that folder's");
    check([NSFileManager.defaultManager fileExistsAtPath:path], "sessions: and the original stays");
    check([session_history_read(nil) filteredArrayUsingPredicate:mine].count == 1, "sessions: listed once");
}

/*
 * test_context — finding, reading and saving context files.
 */
static void
test_context(void)
{
    NSString *project = [NSHomeDirectory() stringByAppendingPathComponent:@"project"];
    NSString *real = check_write(@"elsewhere/SKILL.md", @"skill"), *settings, *link;
    NSMutableDictionary<NSString *, context_file *> *found = [NSMutableDictionary dictionary];
    NSDate *modified = nil;

    check_write(@".claude/CLAUDE.md", @"mine");
    check_write(@"project/CLAUDE.md", @"the project's");
    check_write(@"project/.claude/commands/deep/ship.md", @"ship");
    check_write([NSString stringWithFormat:@".claude/projects/%@/memory/fact.md", claude_project_name(project)], @"fact");
    settings = check_write(@".claude/settings.json", @"{}");
    [NSFileManager.defaultManager setAttributes:@{ NSFilePosixPermissions : @0600 } ofItemAtPath:settings error:NULL];
    [NSFileManager.defaultManager createDirectoryAtPath:claude_path(@"skills") withIntermediateDirectories:YES
                                             attributes:nil error:NULL];
    link = claude_path(@"skills/linked");
    symlink(real.stringByDeletingLastPathComponent.fileSystemRepresentation, link.fileSystemRepresentation);

    for (context_file *file in context_files_read(@[ project ])) {
        found[[file.path substringFromIndex:NSHomeDirectory().length + 1]] = file;
    }
    check_str(found[@".claude/CLAUDE.md"].location, @"All projects", @"context: the user's own");
    check_str(found[@"project/CLAUDE.md"].location, @"~/project", @"context: a project's");
    check(found[@"project/.claude/commands/deep/ship.md"].kind == context_kind_agent, "context: a command in a folder");
    check_str(found[@".claude/skills/linked/SKILL.md"].name, @"linked", @"context: a skill that is a link");
    check_str(found[[NSString stringWithFormat:@".claude/projects/%@/memory/fact.md", claude_project_name(project)]]
                  .location, @"~/project", @"context: memory, by its project's folder");

    check_str(context_file_load(settings, &modified, NULL), @"{}", @"context: a file's text");
    check(context_file_save(settings, @"{\"a\":1}", NULL), "context: saved");
    check_str(context_file_load(settings, &modified, NULL), @"{\"a\":1}", @"context: and there");
    check([[NSFileManager.defaultManager attributesOfItemAtPath:settings error:NULL] filePosixPermissions] == 0600,
          "context: still private");
    check(context_file_save([link stringByAppendingPathComponent:@"SKILL.md"], @"new", NULL), "context: through a link");
    check_str(context_file_load(real, &modified, NULL), @"new", @"context: to the file itself");
    check([NSFileManager.defaultManager destinationOfSymbolicLinkAtPath:link error:NULL] != nil,
          "context: the link is still one");
}

/*
 * test_script — the script a Terminal window runs, with a claude that only
 * says how it was called.
 */
static void
test_script(void)
{
    NSString *folder = check_write(@"it's a $HOME/x", @"").stringByDeletingLastPathComponent;
    NSString *script = check_write(@"run.command", terminal_script(folder, session));
    NSString *claude = check_write(@"bin/claude", @"#!/bin/sh\necho \"$PWD|$*\" > \"$HOME/called\"\n");
    NSTask *task = [[NSTask alloc] init];

    chmod(claude.fileSystemRepresentation, 0700);
    task.executableURL = [NSURL fileURLWithPath:@"/bin/sh"];
    task.arguments = @[ script ];
    task.environment = @{ @"HOME" : NSHomeDirectory(), @"SHELL" : @"/usr/bin/true", @"TERM" : @"dumb",
                          @"PATH" : [claude.stringByDeletingLastPathComponent stringByAppendingString:@":/usr/bin:/bin"] };
    [task launchAndReturnError:NULL];
    [task waitUntilExit];
    check_str([NSString stringWithContentsOfFile:[NSHomeDirectory() stringByAppendingPathComponent:@"called"]
                                        encoding:NSUTF8StringEncoding error:NULL],
              ([NSString stringWithFormat:@"%@|--resume %@\n", folder, session]),
              @"script: the session, resumed in its folder");
    check(![NSFileManager.defaultManager fileExistsAtPath:script], "script: it cleans up after itself");
}

/*
 * main — run them.
 */
int
main(void)
{
    @autoreleasepool {
        check_sandbox();
        test_reader();
        test_day();
        test_monitor();
        test_work_time();
        test_words();
        test_instances();
        test_sessions();
        test_context();
        test_script();
    }
    return check_result();
}
