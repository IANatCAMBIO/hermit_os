/*
 * autotype_test — Auto-Type turns a sequence into key presses: special
 * keys ({TAB}, {ENTER}, ~) in any letter case, with modifiers (+ shift,
 * ^ control, % option); function keys {F1} to {F19}, with the invalid
 * {F0} and {F20} typed as text; placeholders typed character by
 * character, emoji included, and repeated ({USERNAME 3}); custom fields
 * looked up by key, exactly with {S:...} and ignoring case with {s:...}.
 * Braces in a field's value are text. MacPass's MPTestAutotype.
 */

#import <Carbon/Carbon.h>

#import "check.h"
#import "MPAutotypeCommand.h"
#import "MPAutotypeContext.h"
#import "MPAutotypeKeyPress.h"
#import "MPKeyMapper.h"
#import "MPSettingsHelper.h"

/*
 * sample_entry — the entry every sequence here is typed for; its password
 * holds an emoji made of several code points.
 *
 * Inputs: none
 * Output: the entry.
 */
static KPKEntry *
sample_entry(void)
{
    KPKEntry *entry = [[KPKEntry alloc] init];
    entry.title    = @"Title";
    entry.url      = @"www.myurl.com";
    entry.username = @"User Name";
    entry.password = @"Pass👩🏿‍🔧word";
    return entry;
}

/*
 * commands_for — the commands Auto-Type would run for a sequence.
 *
 * Inputs:
 *   entry    — the entry
 *   sequence — the sequence
 *
 * Output: the commands.
 */
static NSArray *
commands_for(KPKEntry *entry, NSString *sequence)
{
    return [MPAutotypeCommand commandsForContext:[[MPAutotypeContext alloc] initWithEntry:entry andSequence:sequence]];
}

/*
 * check_count — the number of commands a sequence produced.
 *
 * Inputs:
 *   commands — the commands
 *   count    — how many there should be
 *   label    — the sequence, for the message
 *
 * Output: whether the count was right.
 */
static BOOL
check_count(NSArray *commands, NSUInteger count, NSString *label)
{
    return check(commands.count == count, [NSString stringWithFormat:@"%@: %lu commands (got %lu)", label,
                                              (unsigned long)count, (unsigned long)commands.count]);
}

/*
 * check_key — one command presses a key with modifiers, typing no text.
 *
 * Inputs:
 *   commands — the commands
 *   index    — which one
 *   key_code — the virtual key it should press
 *   modifier — the modifier flags it should hold
 *   label    — what to call it in the message
 *
 * Output: none
 */
static void
check_key(NSArray *commands, NSUInteger index, CGKeyCode key_code, CGEventFlags modifier, NSString *label)
{
    MPAutotypeKeyPress *press = index < commands.count ? commands[index] : nil;
    check([press isKindOfClass:MPAutotypeKeyPress.class] && press.character == nil
              && press.key.keyCode == key_code && press.key.modifier == modifier,
          [NSString stringWithFormat:@"%@ presses key %u with modifiers 0x%llx", label, key_code,
                                     (unsigned long long)modifier]);
}

/*
 * check_typed — a run of commands types a text, one character (composed
 * character sequence) each, without a key code or modifiers.
 *
 * Inputs:
 *   commands — the commands
 *   start    — the first command of the run
 *   text     — the text the run should type
 *
 * Output: none
 */
static void
check_typed(NSArray *commands, NSUInteger start, NSString *text)
{
    __block BOOL       ok    = YES;
    __block NSUInteger index = start;

    [text enumerateSubstringsInRange:NSMakeRange(0, text.length)
                             options:NSStringEnumerationByComposedCharacterSequences
                          usingBlock:^(NSString *character, NSRange range, NSRange enclosing, BOOL *stop) {
        MPAutotypeKeyPress *press = index < commands.count ? commands[index] : nil;
        ok = ok && [press isKindOfClass:MPAutotypeKeyPress.class] && [press.character isEqualToString:character]
             && press.key.keyCode == 0 && press.key.modifier == 0;
        index++;
    }];
    check(ok, [NSString stringWithFormat:@"commands %lu to %lu type \"%@\"", (unsigned long)start,
                                         (unsigned long)index - 1, text]);
}

/*
 * control_flag — the modifier Vault sends for ^: control, or command when
 * the "send command for control" setting is on.
 *
 * Inputs: none
 * Output: the flag.
 */
static CGEventFlags
control_flag(void)
{
    return [NSUserDefaults.standardUserDefaults boolForKey:kMPSettingsKeySendCommandForControlKey]
               ? kCGEventFlagMaskCommand
               : kCGEventFlagMaskControl;
}

/*
 * check_special_keys_any_case — special keys are recognised in any letter
 * case, ~ is Enter, and {SHIFT} modifies the key after it.
 *
 * Inputs:
 *   entry — the sample entry
 *
 * Output: none
 */
static void
check_special_keys_any_case(KPKEntry *entry)
{
    NSString *sequence = @"{TAB}{ENTER}~{tAb}{ShIfT}{enter}";
    NSArray  *commands = commands_for(entry, sequence);

    if (!check_count(commands, 5, sequence)) {
        return;
    }
    check_key(commands, 0, kVK_Tab, 0, @"{TAB}");
    check_key(commands, 1, kVK_Return, 0, @"{ENTER}");
    check_key(commands, 2, kVK_Return, 0, @"~");
    check_key(commands, 3, kVK_Tab, 0, @"{tAb}");
    check_key(commands, 4, kVK_Return, kCGEventFlagMaskShift, @"{ShIfT}{enter}");
}

/*
 * check_custom_attribute_case — {s:key} finds a custom field ignoring
 * case and {S:key} matches it exactly.
 *
 * Inputs:
 *   entry — the sample entry (custom fields are added to it)
 *
 * Output: none
 */
static void
check_custom_attribute_case(KPKEntry *entry)
{
    KPKAttribute *lower = [[KPKAttribute alloc] initWithKey:@"custom" value:@"value"];
    KPKAttribute *upper = [[KPKAttribute alloc] initWithKey:@"CUSTOM" value:@"VALUE"];
    KPKAttribute *mixed = [[KPKAttribute alloc] initWithKey:@"CuStOm" value:@"VaLuE"];
    KPKAttribute *other = [[KPKAttribute alloc] initWithKey:@"custoM" value:@"valuE"];

    for (KPKAttribute *attribute in @[ lower, upper, mixed, other ]) {
        [entry addCustomAttribute:attribute];
    }
    entry.autotype.defaultKeystrokeSequence =
        [NSString stringWithFormat:@"{USERNAME}{s:%@}{S:%@}{s:%@}", lower.key, mixed.key, upper.key];
    MPAutotypeContext *context = [[MPAutotypeContext alloc] initWithDefaultSequenceForEntry:entry];
    check_str([context.normalizedCommand kpk_finalValueForEntry:context.entry],
              [NSString stringWithFormat:@"%@%@%@%@", entry.username, lower.value, mixed.value, upper.value],
              @"custom fields: {s:} and {S:} find the right field");
}

/*
 * check_repetition — {USERNAME 3} types the user name three times, and a
 * custom field whose key ends in a number is not repeated.
 *
 * Inputs:
 *   entry — the sample entry (a custom field is added to it)
 *
 * Output: none
 */
static void
check_repetition(KPKEntry *entry)
{
    KPKAttribute *numbered = [[KPKAttribute alloc] initWithKey:@"NoRepeat 3" value:@"NoRepeatValue"];
    [entry addCustomAttribute:numbered];

    NSString *sequence = [NSString stringWithFormat:@"{S:%@}{USERNAME 3}", numbered.key];
    NSArray  *commands = commands_for(entry, sequence);
    if (!check_count(commands, 40, sequence)) {
        return;
    }
    check_typed(commands, 0, @"NoRepeatValueUser NameUser NameUser Name");
}

/*
 * check_function_keys — {F1} to {F19} press function keys, with
 * modifiers; {F0} and {F20} are not keys and are typed as text.
 *
 * Inputs:
 *   entry — the sample entry
 *
 * Output: none
 */
static void
check_function_keys(KPKEntry *entry)
{
    NSString *sequence = @"{F0}{F1}{F2}{F3}{F4}{F5}^%{F6}{F7}{F19}{F20}";
    NSArray  *commands = commands_for(entry, sequence);

    if (!check_count(commands, 17, sequence)) {
        return;
    }
    check_typed(commands, 0, @"{F0}");
    check_key(commands, 4, kVK_F1, 0, @"{F1}");
    check_key(commands, 5, kVK_F2, 0, @"{F2}");
    check_key(commands, 6, kVK_F3, 0, @"{F3}");
    check_key(commands, 7, kVK_F4, 0, @"{F4}");
    check_key(commands, 8, kVK_F5, 0, @"{F5}");
    check_key(commands, 9, kVK_F6, control_flag() | kCGEventFlagMaskAlternate, @"^%{F6}");
    check_key(commands, 10, kVK_F7, 0, @"{F7}");
    check_key(commands, 11, kVK_F19, 0, @"{F19}");
    check_typed(commands, 12, @"{F20}");
}

/*
 * check_control_t — ^T presses the T key, unshifted (the modifiers given
 * replace the shift an upper-case T would need), with control (or
 * command, see control_flag).
 *
 * Inputs:
 *   commands — the commands
 *   label    — what to call the command in the message
 *
 * Output: none
 */
static void
check_control_t(NSArray *commands, NSString *label)
{
    MPAutotypeKeyPress *press = commands.firstObject;
    check([press isKindOfClass:MPAutotypeKeyPress.class]
              && [[MPKeyMapper stringForKey:press.key.keyCode] isEqualToString:@"t"]
              && press.key.modifier == control_flag(),
          [NSString stringWithFormat:@"%@ presses the t key with control", label]);
}

/*
 * check_command_creation — whole sequences: placeholders, keys and
 * literal text in order, with modifiers.
 *
 * Inputs:
 *   entry — the sample entry
 *
 * Output: none
 */
static void
check_command_creation(KPKEntry *entry)
{
    NSString *first    = @"{USERNAME}{TAB}{PASSWORD}{ENTER}";
    NSArray  *commands = commands_for(entry, first);
    if (check_count(commands, 20, first)) {
        check_typed(commands, 0, @"User Name");
        check_key(commands, 9, kVK_Tab, 0, @"{TAB}");
        check_typed(commands, 10, @"Pass👩🏿‍🔧word");
        check_key(commands, 19, kVK_Return, 0, @"{ENTER}");
    }

    NSString *second = @"^T{USERNAME}%+^{TAB}Whoo{PASSWORD}{ENTER}";
    commands = commands_for(entry, second);
    if (check_count(commands, 25, second)) {
        check_control_t(commands, @"^T");
        check_typed(commands, 1, @"User Name");
        check_key(commands, 10, kVK_Tab, control_flag() | kCGEventFlagMaskShift | kCGEventFlagMaskAlternate,
                  @"%+^{TAB}");
        check_typed(commands, 11, @"WhooPass👩🏿‍🔧word");
        check_key(commands, 24, kVK_Return, 0, @"{ENTER}");
    }

    commands = commands_for(entry, @"^T");
    if (check_count(commands, 1, @"^T")) {
        check_control_t(commands, @"^T alone");
    }
}

/*
 * check_values_are_text — braces in a field are typed, not taken for keys;
 * a placeholder in a field is still filled in, and a modifier before a
 * placeholder takes its first character only.
 *
 * Inputs:
 *   entry — the sample entry
 *
 * Output: none
 */
static void
check_values_are_text(KPKEntry *entry)
{
    entry.password = @"ab{TAB}c{USERNAME}d{DELAY 9}";
    NSString *typed    = @"ab{TAB}cUser Named{DELAY 9}";
    NSArray  *commands = commands_for(entry, @"{PASSWORD}{ENTER}");
    if (check_count(commands, typed.length + 1, @"a password with braces")) {
        check_typed(commands, 0, typed);
        check_key(commands, typed.length, kVK_Return, 0, @"{ENTER} after it");
    }

    entry.password = @"t{ENTER}";
    commands = commands_for(entry, @"^{PASSWORD}");
    if (check_count(commands, 8, @"^{PASSWORD}")) {
        check_control_t(commands, @"^ before a password");
        check_typed(commands, 1, @"{ENTER}");
    }
}

/*
 * main — run the checks, each on a fresh sample entry.
 *
 * Inputs: none used
 * Output: 0 when every check passed, 1 otherwise.
 */
int
main(int argc, const char *argv[])
{
    @autoreleasepool {
        check_setup();
        check_special_keys_any_case(sample_entry());
        check_custom_attribute_case(sample_entry());
        check_repetition(sample_entry());
        check_function_keys(sample_entry());
        check_command_creation(sample_entry());
        check_values_are_text(sample_entry());
        return check_result();
    }
}
