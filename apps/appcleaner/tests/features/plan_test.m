/*
 * plan_test.m — what the window does without the window: the plan of an app's
 * deletion, an orphan scan's plans, reading Claude's answers, and running
 * other programs.  Its apps and files are made up, in the scratch home folder
 * `make test-features` gives it; nothing is moved to the Trash.
 */
#import "app_inventory.h"
#import "shared_claude.h"
#import "delete_plan.h"
#import "shared_subprocess.h"

#include "scan.h"
#include "test_check.h"

/*
 * make_app — a made-up app bundle.
 *
 * Inputs:
 *   path  — where
 *   ident — its bundle ID
 */
static void
make_app(NSString *path, NSString *ident)
{
    NSString *contents = [path stringByAppendingPathComponent:@"Contents"];

    [NSFileManager.defaultManager createDirectoryAtPath:contents withIntermediateDirectories:YES attributes:nil error:NULL];
    [@{ @"CFBundleIdentifier" : ident, @"CFBundlePackageType" : @"APPL" }
        writeToURL:[NSURL fileURLWithPath:[contents stringByAppendingPathComponent:@"Info.plist"]] error:NULL];
}

/*
 * entry_at — a plan's entry for a path.
 *
 * Inputs:
 *   plan — the plan
 *   path — the path
 * Output:
 *   the entry, or nil.
 */
static plan_entry *
entry_at(delete_plan *plan, NSString *path)
{
    for (plan_entry *entry in plan.entries) {
        if ([entry.path isEqualToString:path]) {
            return entry;
        }
    }
    return nil;
}

/*
 * test_plan — an app's plan: the bundle first, its own files ticked, a file
 * that only looks like its own not.
 *
 * Inputs:
 *   home — the scratch home folder
 */
static void
test_plan(NSString *home)
{
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *app = [home stringByAppendingPathComponent:@"Applications/Zzqxwidget.app"];
    NSString *support = [home stringByAppendingPathComponent:@"Library/Application Support"];
    NSString *own = [support stringByAppendingPathComponent:@"Zzqxwidget"];
    NSString *similar = [support stringByAppendingPathComponent:@"Zzqxwidget Companion"];
    delete_plan *plan;

    make_app(app, @"com.example.zzqxwidget");
    for (NSString *folder in @[ own, similar ]) {
        [fm createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:NULL];
    }
    check(app_is_candidate(app), "candidate: an ordinary app may be deleted");
    check(!app_is_candidate(own), "candidate: a folder may not");
    make_app([home stringByAppendingPathComponent:@"Applications/Fake.app"], @"com.apple.fake");
    check(!app_is_candidate([home stringByAppendingPathComponent:@"Applications/Fake.app"]),
          "candidate: one of Apple's may not");

    plan = plan_build(app, NULL, 0, SCAN_SENSITIVITY_ENHANCED);
    check([plan.entries.firstObject.path isEqualToString:app] && plan.entries.firstObject.selected,
          "plan: the bundle is first, and ticked");
    check_str(plan.bundle_path, app, @"plan: it knows the bundle, for the stub");
    check(entry_at(plan, own).selected, "plan: the app's own folder is ticked");
    check(entry_at(plan, similar) != nil && !entry_at(plan, similar).selected,
          "plan: a folder with a longer name is listed, unticked");
    check(entry_at(plan_build(app, NULL, 0, SCAN_SENSITIVITY_STRICT), similar) == nil,
          "plan: strict matching leaves it out");
}

/*
 * test_orphans — an orphan scan's plans have nothing ticked.
 */
static void
test_orphans(void)
{
    orphan_item_t items[2] = { { .path = "/tmp/zzqx/a", .size = 2000 }, { .path = "/tmp/zzqx/b", .size = 1000 } };
    orphan_group_t groups[2] = {
        { .label = "Gone", .items = items, .count = 2, .total_size = 3000, .confidence = ORPHAN_CONFIDENCE_STRONG },
        { .label = "Empty", .confidence = ORPHAN_CONFIDENCE_WEAK },
    };
    orphan_list_t list = { .groups = groups, .count = 2 };
    NSArray<delete_plan *> *plans = plans_from_orphans(&list);

    check(plans.count == 1, "orphans: a group without files is left out");
    check_str(plans.firstObject.name, @"Gone", @"orphans: the group's name");
    check(plans.firstObject.entries.count == 2, "orphans: its files");
    check(![[plans.firstObject.entries valueForKey:@"selected"] containsObject:@YES], "orphans: nothing is ticked");
    check(plans.firstObject.bundle_path == nil, "orphans: no bundle, so no stub");
    check([plans.firstObject.detail hasSuffix:@"likely orphan"], "orphans: how sure the scan is");
}

/*
 * test_answers — the list in a reply, whatever is around it.
 */
static void
test_answers(void)
{
    check(shared_claude_json_array(@"[{\"i\":0,\"note\":\"a\"}]").count == 1, "answer: a bare list");
    check(shared_claude_json_array(@"Here it is:\n```json\n[{\"i\":0},{\"i\":1}]\n```\nDone.").count == 2,
          "answer: a list with talk around it");
    check(shared_claude_json_array(@"[{\"i\":0,\"note\":\"a\"},{\"i\":1,\"note\":\"cut of").count == 1,
          "answer: what came of a list cut short");
    check(shared_claude_json_array(@"Not logged in") == nil, "answer: no list");
    check(shared_claude_json_array(@"") == nil && shared_claude_json_array(nil) == nil, "answer: nothing");
}

/*
 * test_subprocess — input, output, and the ways a program can end.
 */
static void
test_subprocess(void)
{
    NSString *large = [@"" stringByPaddingToLength:1 << 20 withString:@"0123456789abcdef" startingAtIndex:0];
    NSDate *start = [NSDate date];
    NSString *errors = nil;
    BOOL timed_out = NO;
    int status = -2;

    check(shared_subprocess_run(@"/bin/cat", @[], large, 20, nil, NULL, NULL, &status).length == large.length && status == 0,
          "run: a megabyte in and out again");
    shared_subprocess_run(@"/usr/bin/true", @[], large, 20, nil, NULL, NULL, &status);
    check(status == 0, "run: a program that reads none of its input does not end this one");
    shared_subprocess_run(@"/bin/sh", @[ @"-c", @"echo no >&2; exit 3" ], nil, 20, nil, &errors, NULL, &status);
    check(status == 3 && [errors isEqualToString:@"no"], "run: the exit status and standard error");
    check(shared_subprocess_run(@"/nonexistent", @[], nil, 20, nil, &errors, NULL, &status) == nil && status == -1,
          "run: a program that is not there");

    check([shared_subprocess_data(@"/bin/sh", @[ @"-c", @"echo no >&2; cat; printf 'a\\000\\377'" ], nil, 0, nil, NULL, NULL,
                                  &status) isEqualToData:[NSData dataWithBytes:"a\0\377" length:3]] && status == 0,
          "run: bytes that are not text, with no input and no time limit");

    start = [NSDate date];
    shared_subprocess_run(@"/bin/sh", @[ @"-c", @"trap '' TERM; while :; do sleep 0.2; done" ], nil, 0.5, nil, NULL,
                   &timed_out, &status);
    check(timed_out && status == -1 && -start.timeIntervalSinceNow < 10,
          "run: one that ignores being stopped is killed");
    shared_subprocess_run(@"/bin/sleep", @[ @"30" ], nil, 20, ^BOOL { return YES; }, NULL, &timed_out, &status);
    check(!timed_out && -start.timeIntervalSinceNow < 12, "run: cancelled is not timed out");

    check_str(shared_subprocess_run(@"/bin/sh", @[ @"-c", [@"printf %s " stringByAppendingString:
                                                       shared_subprocess_quote(@"it's $HOME \"here\"")] ],
                             nil, 20, nil, NULL, NULL, NULL),
              @"it's $HOME \"here\"", @"quote: a shell gives the word back unchanged");
}

/*
 * main — run them all.
 */
int
main(void)
{
    @autoreleasepool {
        NSString *home = @(getenv("HOME") ?: "");

        if (![home containsString:@"/dev/test/"]) {
            fprintf(stderr, "refusing to run: HOME must be under dev/test/ (run the tests with `make test`)\n");
            return 2;
        }
        test_plan(home);
        test_orphans();
        test_answers();
        test_subprocess();
    }
    return check_result();
}
