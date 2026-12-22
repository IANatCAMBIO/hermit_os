/*
 * autotype_test — Auto-Type on a scratch copy of the KDBX sample: the
 * entry's default sequence is evaluated with its fields and becomes the
 * keystrokes Vault would send; global Auto-Type picks the entry for a
 * window whose title matches the entry's title, and a window association
 * with its own sequence for a window its pattern matches; and the
 * Auto-Type builder's Set Autotype Sequence writes the sequence it built
 * into the entry, as the inspector's sequence field would.
 */

#import <Carbon/Carbon.h>

#import "check.h"
#import "MPAutotypeBuilderViewController.h"
#import "MPAutotypeCommand.h"
#import "MPAutotypeContext.h"
#import "MPAutotypeKeyPress.h"

/*
 * typed_text — the text a run of commands types, stopping at the first
 * command that presses a key instead.
 *
 * Inputs:
 *   commands — the commands
 *   start    — the first one to read
 *   next     — receives the index of the command after the text
 *
 * Output: the text.
 */
static NSString *
typed_text(NSArray *commands, NSUInteger start, NSUInteger *next)
{
    NSMutableString *text  = [NSMutableString string];
    NSUInteger       index = start;

    while (index < commands.count && [commands[index] isKindOfClass:MPAutotypeKeyPress.class]
           && [commands[index] character] != nil) {
        [text appendString:[commands[index] character]];
        index++;
    }
    *next = index;
    return text;
}

/*
 * presses — whether a command presses a key without modifiers.
 *
 * Inputs:
 *   commands — the commands
 *   index    — which one
 *   key_code — the key
 *
 * Output: YES when it does.
 */
static BOOL
presses(NSArray *commands, NSUInteger index, CGKeyCode key_code)
{
    MPAutotypeKeyPress *press = index < commands.count ? commands[index] : nil;
    return [press isKindOfClass:MPAutotypeKeyPress.class] && press.character == nil && press.key.keyCode == key_code
           && press.key.modifier == 0;
}

/*
 * check_default_sequence — the sample's default sequence types the user
 * name, Tab, the password and Enter.
 *
 * Inputs:
 *   entry — the sample entry
 *
 * Output: none
 */
static void
check_default_sequence(KPKEntry *entry)
{
    MPAutotypeContext *context = [[MPAutotypeContext alloc] initWithDefaultSequenceForEntry:entry];
    check(context.valid, @"default sequence: the entry's context is valid");
    check_str([context.normalizedCommand kpk_finalValueForEntry:context.entry], @"Username{TAB}password{ENTER}",
              @"default sequence: placeholders are filled in from the entry");

    NSArray   *commands = [MPAutotypeCommand commandsForContext:context];
    NSUInteger next     = 0;
    check_str(typed_text(commands, 0, &next), @"Username", @"keystrokes: the user name is typed first");
    check(presses(commands, next, kVK_Tab), @"keystrokes: then Tab is pressed");
    check_str(typed_text(commands, next + 1, &next), @"password", @"keystrokes: then the password is typed");
    check(presses(commands, next, kVK_Return) && next + 1 == commands.count, @"keystrokes: Enter ends it");
}

/*
 * check_window_matching — global Auto-Type's choice of entry: by title
 * (Vault's default), and by a window association's pattern, which brings
 * its own sequence.
 *
 * Inputs:
 *   document — the unlocked sample
 *   entry    — its entry
 *
 * Output: none
 */
static void
check_window_matching(MPDocument *document, KPKEntry *entry)
{
    NSArray *contexts = [document autotypContextsForWindowTitle:@"Login - Entry - Browser" preferredEntry:nil];
    check(contexts.count == 1 && [contexts.firstObject entry] == entry,
          @"global: a window whose title holds the entry's title picks the entry");
    contexts = [document autotypContextsForWindowTitle:@"Some Other Window" preferredEntry:nil];
    check(contexts.count == 0, @"global: an unrelated window picks nothing");

    [entry.autotype addAssociation:[[KPKWindowAssociation alloc] initWithWindowTitle:@"*Scratch Mail*"
                                                                   keystrokeSequence:@"{PASSWORD}{ENTER}"]];
    contexts = [document autotypContextsForWindowTitle:@"Inbox - Scratch Mail" preferredEntry:nil];
    check(contexts.count == 1 && [[[contexts.firstObject normalizedCommand] kpk_finalValueForEntry:entry] isEqualToString:@"password{ENTER}"],
          @"global: a window association's pattern picks the entry, with the association's sequence");
}

/*
 * check_builder — Set Autotype Sequence in the builder: it starts from the
 * sequence in the field it was opened for, and writes what was built, with
 * a command from the list in its long form, to the entry through that
 * field's binding.
 *
 * Inputs:
 *   entry — the sample entry
 *
 * Output: none
 */
static void
check_builder(KPKEntry *entry)
{
    NSTextField *field = [NSTextField textFieldWithString:@""];
    [field bind:NSValueBinding toObject:entry withKeyPath:@"autotype.defaultKeystrokeSequence" options:nil];
    entry.autotype.defaultKeystrokeSequence = @"{USERNAME}";

    MPAutotypeBuilderViewController *builder = [[MPAutotypeBuilderViewController alloc] init];
    builder.sequenceField = field;
    [builder view];
    [builder viewWillAppear];

    NSTokenField *tokens = [builder valueForKey:@"commandBuilderTokenField"];
    check([tokens.objectValue isEqual:@[ @"{USERNAME}" ]], @"builder: it starts from the entry's sequence");
    tokens.objectValue = [tokens.objectValue arrayByAddingObjectsFromArray:@[ @"{TAB}", @"{PASSWORD}", @"~ {ENTER}" ]];
    [builder setAutotypeSequence:nil];
    check_str(entry.autotype.defaultKeystrokeSequence, @"{USERNAME}{TAB}{PASSWORD}{ENTER}",
              @"builder: Set Autotype Sequence writes the built sequence to the entry");
    [field unbind:NSValueBinding];
}

/*
 * main — run the checks.
 *
 * Inputs: none used
 * Output: 0 when every check passed, 1 otherwise.
 */
int
main(int argc, const char *argv[])
{
    @autoreleasepool {
        check_setup();
        check_launch_app();

        MPDocument *document = check_open_sample(@"test_password_1234.kdbx");
        if (check_unlock(document)) {
            KPKEntry *entry = document.tree.allEntries.firstObject;
            check_default_sequence(entry);
            check_window_matching(document, entry);
            check_builder(entry);
        }
        return check_result();
    }
}
