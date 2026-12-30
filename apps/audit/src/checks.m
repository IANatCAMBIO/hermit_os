/*
 * checks.m — the checks of a security audit.
 */
#import "checks.h"

#import "audit_event.h"
#import "evidence.h"
#import "shared_subprocess.h"

static const NSTimeInterval tool_timeout = 20;

static NSString *const tabs = @"/private/var/at/tabs/";
static NSString *const sudoers = @"/private/etc/sudoers";
static NSString *const sudoers_original = @"/System/Library/Templates/Data/private/etc/sudoers";
static NSString *const authorized_keys = @"/.ssh/authorized_keys";
static NSString *const hosts = @"/private/etc/hosts";

/* Pages of System Settings. */
static NSString *const page_accounts = @"com.apple.Users-Groups-Settings.extension";
static NSString *const page_airdrop = @"com.apple.AirDrop-Handoff-Settings.extension";
static NSString *const page_filevault = @"com.apple.settings.PrivacySecurity.extension?FileVault";
static NSString *const page_full_disk = @"com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles";
static NSString *const page_lock = @"com.apple.Lock-Screen-Settings.extension";

static NSString *const unread = @"Audit could not read it. Run the audit again and give an administrator’s password.";

/* An audit under way. */
@interface audit_work : NSObject
@property (nonatomic, strong) NSArray<finding *> *findings;
@property (nonatomic, strong) NSDictionary<NSString *, NSString *> *protected;  /* by path; nil: not read */
@property (nonatomic, copy) checks_probe probe;
@property (nonatomic, strong) NSMutableArray<issue *> *issues;
@property (nonatomic, strong) NSMutableArray<NSString *> *unseen;               /* checks_run's */
@end

@implementation audit_work
@end

/*
 * add — add an issue.
 *
 * Inputs:
 *   work                       — the audit
 *   row_id, severity, title,
 *   found, why, fix, cure      — the issue's
 *
 * Output: the issue.
 */
static issue *
add(audit_work *work, NSString *row_id, issue_severity severity, NSString *title, NSString *found, NSString *why,
    NSString *fix, remedy *cure)
{
    issue *made = [[issue alloc] init];

    made.row_id = row_id;
    made.severity = severity;
    made.title = title;
    made.found = found;
    made.why = why;
    made.fix = fix;
    made.cure = cure;
    @synchronized (work.issues) {
        [work.issues addObject:made];
    }
    return made;
}

/*
 * miss — note that something could not be looked at.
 *
 * Inputs:
 *   work   — the audit
 *   row_id — the issue's that may be there, or how several begin
 */
static void
miss(audit_work *work, NSString *row_id)
{
    @synchronized (work.unseen) {
        [work.unseen addObject:row_id];
    }
}

/*
 * is_protected — whether a finding is a file that only root, or another user,
 * can read, and that an audit has to look into.
 *
 * Inputs:
 *   path — the file
 *
 * Output: YES if so.
 */
static BOOL
is_protected(NSString *path)
{
    return [path hasPrefix:tabs] || [path isEqualToString:sudoers] || [path hasPrefix:@"/private/etc/sudoers.d/"] ||
           [path hasSuffix:authorized_keys];
}

/*
 * add_file — add an issue about a finding that is a file or an app.
 *
 * Inputs:
 *   work                  — the audit
 *   entry                 — the finding
 *   severity … cure       — add's
 */
static void
add_file(audit_work *work, finding *entry, issue_severity severity, NSString *title, NSString *found, NSString *why,
         NSString *fix, remedy *cure)
{
    issue *made = add(work, entry.row_id, severity, title, found, why, fix, cure);

    made.path = audit_plain_text(entry.name);
    made.unread = [found isEqualToString:unread];
    made.basis = made.unread ? nil : entry.current;
    made.guarded = is_protected(made.path);
}

/*
 * own_lines — the lines of a configuration file that say something.
 *
 * Inputs:
 *   text — the file
 *
 * Output: them, without comments and empty ones.
 */
static NSArray<NSString *> *
own_lines(NSString *text)
{
    NSMutableArray<NSString *> *lines = [NSMutableArray array];

    for (NSString *line in [text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        NSString *plain = [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];

        /* sudoers has directives that look like comments. */
        if (plain.length > 0 && (![plain hasPrefix:@"#"] || [plain hasPrefix:@"#include"])) {
            [lines addObject:line];
        }
    }
    return lines;
}

/* ── Settings ───────────────────────────────────────────────────────────── */

static NSString *const recovery_steps =
    @"Only Recovery can change this. Shut the Mac down, hold the power button until the startup options appear, choose "
     "Options, then Utilities ▸ Terminal, and type the command. ";

static NSString *const partial_sip =
    @"Ammonia needs two parts of SIP off: debugging, to put code into apps, and NVRAM, for its boot argument. The rest it "
     "should not need, but nobody has tried that on this Mac, Apple does not support SIP in parts, and Audit’s own helper "
     "may stop hearing events. If something stops working, “csrutil disable” in Recovery brings back what you have now.";

static NSString *const full_disk_row = @"advice\tfull disk access";

static NSString *const partial_command = @"csrutil enable --without debug --without nvram";

/*
 * is_answered — whether a setting's record says how the setting is.
 *
 * Inputs:
 *   name — the setting
 *   now  — the record's value
 *
 * Output: NO if it could not be read, or is an error by the tool asked.
 */
static BOOL
is_answered(NSString *name, NSString *now)
{
    NSString *sign = @{ @"Gatekeeper" : @"assessments ", @"FileVault" : @"FileVault is ", @"Firewall" : @"State = " }[name];

    return ![now hasPrefix:@"cannot"] && (sign == nil || [now containsString:sign]);
}

/*
 * check_setting — what one setting of the helper's records comes to.
 *
 * Inputs:
 *   work  — the audit
 *   entry — the finding
 */
static void
check_setting(audit_work *work, finding *entry)
{
    NSString *name = entry.name, *now = audit_plain_text(entry.current), *found;

    if (!is_answered(name, now)) {
        miss(work, entry.row_id);
        if ([name isEqualToString:@"SIP: debugging and injection"]) {
            miss(work, full_disk_row);
        }
        return;
    }
    found = [NSString stringWithFormat:@"%@: %@", name, now];
    if ([name isEqualToString:@"SIP: system files"] && [now isEqualToString:@"off"]) {
        add(work, entry.row_id, issue_medium, @"macOS does not protect its own files", found,
            @"A program that becomes root can change what System Integrity Protection (SIP) guards: Apple’s files outside "
             "the sealed system volume, the list of privacy permissions, and the security policy. It can also stop or "
             "alter your security software, and Audit’s helper.",
            [@"Turn this part of SIP back on. " stringByAppendingString:partial_sip],
            remedy_type(partial_command, recovery_steps));
    } else if ([name isEqualToString:@"SIP: debugging and injection"] && [now isEqualToString:@"off"]) {
        add(work, entry.row_id, issue_medium, @"Any program can put code into another", found,
            @"This is the largest gap that turning SIP off leaves. A malicious program that runs as you, without a "
             "password, can load its code into other apps, Apple’s too, and then acts as them: it reads what they show and "
             "uses the permissions you gave them.",
            @"Ammonia works by exactly this, so it cannot be fixed while you use it. Turning SIP on (“csrutil enable” in "
             "Recovery) ends the mods. If you keep them, make an exception of this, and give few apps strong permissions.",
            remedy_type(@"csrutil enable", recovery_steps));
        add(work, full_disk_row, issue_medium, @"Apps with strong permissions can be taken over",
            @"Code can be put into any app (see “Any program can put code into another”). macOS does not let Audit read "
             "which apps have Full Disk Access, Accessibility or Screen Recording.",
            @"An app you gave Full Disk Access can read your mail, messages and backups. While code can be put into it, "
             "so can a malicious program. The same holds for Accessibility, which can type and click for you, and for "
             "Screen & System Audio Recording.",
            @"Look through the three lists in Privacy & Security, and switch off each app that does not need it. Then make "
             "an exception of this: Audit cannot see whether you did.",
            remedy_settings(page_full_disk, @"Opens Privacy & Security at Full Disk Access. Accessibility and Screen & System "
                                             "Audio Recording are in the same list. Nothing is changed for you."));
    } else if ([name isEqualToString:@"SIP: NVRAM"] && [now isEqualToString:@"off"]) {
        add(work, entry.row_id, issue_low, @"How the Mac starts can be changed", found,
            @"Root can change protected startup variables, such as the boot arguments, which can weaken macOS from the next "
             "start on.",
            @"Ammonia probably needs this for its boot argument. Without the mods, turn SIP on in Recovery: csrutil enable. "
             "With them, make an exception; Audit watches the boot arguments.",
            remedy_type(@"csrutil enable", recovery_steps));
    } else if ([name isEqualToString:@"SIP: kernel extensions"] && [now isEqualToString:@"off"]) {
        add(work, entry.row_id, issue_medium, @"Kernel extensions need no approval", found,
            @"A program that becomes root can load a kernel extension that you did not approve. Code in the kernel sees "
             "everything, and nothing on the Mac can reliably find it.",
            [@"Turn this part of SIP back on. " stringByAppendingString:partial_sip],
            remedy_type(partial_command, recovery_steps));
    } else if ([name isEqualToString:@"SIP: DTrace"] && [now isEqualToString:@"off"]) {
        add(work, entry.row_id, issue_low, @"System processes can be traced", found,
            @"Root can follow what protected system processes do with DTrace, including data that passes through them, such "
             "as what you type into a password field.",
            [@"If you do not debug macOS itself, turn this part of SIP back on. " stringByAppendingString:partial_sip],
            remedy_type(partial_command, recovery_steps));
    } else if ([name isEqualToString:@"Only a sealed macOS starts"] && [now isEqualToString:@"off"]) {
        add(work, entry.row_id, issue_high, @"The Mac may start an altered macOS", found,
            @"macOS checks its system volume against Apple’s seal when it starts. With that off, malware that became root "
             "once can put itself into macOS and stay through updates.",
            @"Nothing you use needs this off. Turn it on in Recovery: csrutil authenticated-root enable.",
            remedy_type(@"csrutil authenticated-root enable", recovery_steps));
    } else if ([name isEqualToString:@"System volume"] && [now hasPrefix:@"NOT"]) {
        add(work, entry.row_id, issue_high, @"The system volume is not Apple’s", found,
            @"The seal shows that every file of macOS is as Apple made it. Without it, any of them may have been altered.",
            @"Install macOS again from Recovery, over the one you have. Your files stay. Back up first.",
            nil);
    } else if ([name isEqualToString:@"Boot arguments"] && ![now isEqualToString:@"none"]) {
        add(work, entry.row_id, issue_low, @"macOS starts with special arguments", found,
            @"Boot arguments change how the kernel behaves, and some turn protections off. “-arm64e_preview_abi” lets code "
             "that is not Apple’s load into Apple’s own programs.",
            @"Ammonia needs -arm64e_preview_abi for its tweaks. If there is anything else, or you gave the mods up, remove "
             "the arguments and restart.",
            remedy_type(@"sudo nvram -d boot-args", @"Type it in Terminal, then restart. The mods stop loading into "
                                                     "Apple’s apps until the argument is back."));
    } else if ([name isEqualToString:@"Gatekeeper"] && [now containsString:@"disabled"]) {
        add(work, entry.row_id, issue_high, @"Downloaded apps are not checked", found,
            @"Gatekeeper refuses apps from the internet that no known developer signed or that Apple found to be malware. "
             "Off, one double-click runs anything.",
            @"Turn it on. An app you trust can still be opened by itself, in Privacy & Security.",
            remedy_run(@"Turn On Gatekeeper", @"spctl --global-enable", @"Gatekeeper checks downloaded apps again. Apps you "
                                                                         "have opened before go on working."));
    } else if ([name isEqualToString:@"FileVault"] && [now containsString:@"is Off"]) {
        add(work, entry.row_id, issue_high, @"The disk is not locked with your password", found,
            @"Whoever has the Mac in their hands can read your files without knowing your password, by starting it in "
             "another way.",
            @"Turn on FileVault. It works in the background. Keep the recovery key somewhere other than on this Mac.",
            remedy_settings(page_filevault, @"Opens Privacy & Security at FileVault. Turn it on there: only you can choose "
                                             "how to keep the recovery key."));
    } else if ([name isEqualToString:@"Firewall"] && [now containsString:@"disabled"]) {
        add(work, entry.row_id, issue_medium, @"The macOS firewall is off", found,
            @"Programs on this Mac that wait for connections can be reached by every device on the same network, such as in "
             "a café. A flaw in one of them is then enough to get in. Sparrow and LuLu look at what goes out, not at this.",
            @"Turn the firewall on. It lets signed programs through by default, so little stops working. Your employer’s "
             "software may set it back.",
            remedy_run(@"Turn On Firewall", @"/usr/libexec/ApplicationFirewall/socketfilterfw --setglobalstate on",
                       @"The macOS firewall goes on. To undo it, use System Settings ▸ Network ▸ Firewall."));
    }
}

/*
 * preference — read a system preference.
 *
 * Inputs:
 *   work   — the audit
 *   domain — the preference file
 *   key    — the key
 *   row_id — the issue's that rests on it
 *
 * Output: its value; nil when it is unset, or could not be read.
 */
static NSString *
preference(audit_work *work, NSString *domain, NSString *key, NSString *row_id)
{
    NSString *value = work.probe(@"/usr/bin/defaults", @[ @"read", domain, key ]);

    if (value.length == 0) {
        miss(work, row_id);
        return nil;
    }
    return [value containsString:@"does not exist"]
        ? nil : [value stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

/*
 * check_preferences — the lock screen, signing in and updates.
 *
 * Inputs:
 *   work — the audit
 */
static void
check_preferences(audit_work *work)
{
    static NSString *const update_domain = @"/Library/Preferences/com.apple.SoftwareUpdate";
    static NSString *const login_domain = @"/Library/Preferences/com.apple.loginwindow";
    static NSString *const lock_row = @"setting\tscreen lock";
    static NSString *const automatic_row = @"setting\tautomatic login";
    static NSString *const guest_row = @"setting\tguest";
    static NSString *const updates_row = @"setting\tsecurity updates";
    NSString *lock = work.probe(@"/usr/sbin/sysadminctl", @[ @"-screenLock", @"status" ]);
    NSString *automatic = preference(work, login_domain, @"autoLoginUser", automatic_row);
    NSMutableArray<NSString *> *off = [NSMutableArray array], *commands = [NSMutableArray array];

    if (![lock containsString:@"screenLock "]) {
        miss(work, lock_row);
    } else if ([lock containsString:@"screenLock is off"]) {
        add(work, lock_row, issue_medium, @"The screen does not ask for a password", @"Screen lock: off",
            @"When the screen saver starts or the display sleeps, whoever sits down at the Mac can use it as you: your "
             "files, mail and signed-in websites. FileVault does not help while you are signed in.",
            @"In Lock Screen, set “Require password after screen saver begins or display is turned off” to “Immediately” or "
             "a few seconds.",
            remedy_settings(page_lock, @"Opens the Lock Screen page. macOS wants your password for the change, so you make "
                                        "it there."));
    }
    if (automatic.length > 0) {
        add(work, automatic_row, issue_high, @"The Mac signs in by itself",
            [@"Signed in at startup: " stringByAppendingString:automatic],
            @"Turning the Mac on is enough to be signed in as you. The password is kept on the disk in a form that is easy "
             "to read.",
            @"In Users & Groups, set “Automatically log in as” to Off.",
            remedy_settings(page_accounts, @"Opens Users & Groups. Set “Automatically log in as” to Off."));
    }
    if ([preference(work, login_domain, @"GuestEnabled", guest_row) isEqualToString:@"1"]) {
        add(work, guest_row, issue_low, @"Guests can use the Mac", @"Guest user: on",
            @"Someone without an account can sign in and run programs, which is a first step to attack the rest.",
            @"In Users & Groups, turn the guest user off.",
            remedy_settings(page_accounts, @"Opens Users & Groups. Turn off the guest user there."));
    }
    for (NSString *key in @[ @"ConfigDataInstall", @"CriticalUpdateInstall" ]) {
        if ([preference(work, update_domain, key, updates_row) isEqualToString:@"0"]) {
            [off addObject:key];
            [commands addObject:[NSString stringWithFormat:@"defaults write %@ %@ -bool true", update_domain, key]];
        }
    }
    if (off.count > 0) {
        add(work, updates_row, issue_high, @"Security updates are not installed by themselves",
            [@"Off: " stringByAppendingString:[off componentsJoinedByString:@", "]],
            @"Apple sends out its list of known malware and fixes for flaws in use by attackers through these. Without "
             "them the Mac stays open to what is already known.",
            @"Turn on “Install Security Responses and system files” under General ▸ Software Update ▸ Automatic Updates.",
            remedy_run(@"Turn On", [commands componentsJoinedByString:@" && "],
                       @"macOS installs security responses and system files by itself. macOS updates themselves stay as you "
                        "have them."));
    }
}

/* ── Who can come in ────────────────────────────────────────────────────── */

/*
 * check_services — macOS's own ways in from another computer.
 *
 * Inputs:
 *   work — the audit
 */
static void
check_services(audit_work *work)
{
    static const struct {
        NSString * __unsafe_unretained label;
        NSString * __unsafe_unretained title;
        NSString * __unsafe_unretained name;
        NSString * __unsafe_unretained why;
        issue_severity severity;
    } services[] = {
        { @"com.openssh.sshd", @"Others can sign in over the network", @"Remote Login",
          @"Whoever has a password or key of an account here can use the Mac from afar, with all that account can do.",
          issue_medium },
        { @"com.apple.screensharing", @"The screen can be used from another computer", @"Screen Sharing",
          @"Whoever has a password of an account here can see and use the screen from afar.", issue_medium },
        { @"com.apple.smbd", @"Folders are shared on the network", @"File Sharing",
          @"Shared folders can be reached by other devices on the same network, and are a known way for malware to spread.",
          issue_low },
    };
    NSString *states = work.probe(@"/bin/launchctl", @[ @"print-disabled", @"system" ]);

    if (![states containsString:@"disabled services"]) {
        miss(work, @"service");
    }
    for (size_t i = 0; i < sizeof services / sizeof services[0]; i++) {
        NSString *on = [NSString stringWithFormat:@"\"%@\" => enabled", services[i].label];

        if ([states containsString:on]) {
            add(work, [@"service\t" stringByAppendingString:services[i].label], services[i].severity, services[i].title,
                [services[i].name stringByAppendingString:@": on"], services[i].why,
                [NSString stringWithFormat:@"If you do not use it, turn it off: System Settings ▸ General ▸ Sharing ▸ %@.",
                                           services[i].name],
                remedy_stop_service(services[i].label,
                                    [NSString stringWithFormat:@"%@ goes off. To undo it, turn it on in System Settings ▸ "
                                                                "General ▸ Sharing.", services[i].name]));
        }
    }
}

/*
 * check_listeners — the user's programs that wait for connections from the
 * network.
 *
 * Inputs:
 *   work — the audit
 */
static void
check_listeners(audit_work *work)
{
    NSString *list = work.probe(@"/usr/sbin/lsof", @[ @"-nP", @"-iTCP", @"-sTCP:LISTEN", @"-Fcn" ]);
    NSMutableDictionary<NSString *, NSMutableSet<NSString *> *> *ports = [NSMutableDictionary dictionary];
    NSString *program = @"";

    /* It prints nothing at all when nothing listens. */
    if (list == nil || (list.length > 0 && ![list containsString:@"\nn"])) {
        miss(work, @"listener");
    }
    for (NSString *line in [list componentsSeparatedByString:@"\n"]) {
        if ([line hasPrefix:@"c"]) {
            program = [line substringFromIndex:1];
        } else if ([line hasPrefix:@"n*:"]) {
            ports[program] = ports[program] ?: [NSMutableSet set];
            [ports[program] addObject:[line substringFromIndex:3]];
        }
    }
    [ports removeObjectForKey:@"rapportd"];     /* Handoff's, on another port each time */
    for (NSString *name in ports) {
        NSArray<NSString *> *sorted = [ports[name].allObjects sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
        NSString *found = [NSString stringWithFormat:@"%@ accepts connections from the network on port %@.", name,
                                                     [sorted componentsJoinedByString:@", "]];

        if ([name hasPrefix:@"ControlCe"] && [ports[name] containsObject:@"7000"]) {
            add(work, @"listener\tAirPlay", issue_low, @"AirPlay Receiver waits for other devices", found,
                @"Devices near you can try to show something on this Mac. It is Apple’s own, but one more program that can "
                 "be reached from every network you join.",
                @"If you do not send video to this Mac, turn off AirPlay Receiver in General ▸ AirDrop & Handoff.",
                remedy_settings(page_airdrop, @"Opens AirDrop & Handoff. Turn off AirPlay Receiver there."));
        } else {
            add(work, [@"listener\t" stringByAppendingString:name], issue_low,
                [NSString stringWithFormat:@"%@ can be reached from the network", name], found,
                @"Every device on the same network can talk to it. If it has a flaw, or asks for no password, that is a way "
                 "in.",
                @"If you do not know why it does so, quit it. Many developer tools have a setting to listen on 127.0.0.1 "
                 "alone. With the macOS firewall on you can refuse it connections.",
                remedy_settings(@"com.apple.Network-Settings.extension?Firewall",
                                @"Opens the firewall’s page, where Options lists the programs that may be reached."));
        }
    }
}

/*
 * check_accounts — who besides the user can administer the Mac, and whether
 * an employer does.
 *
 * Inputs:
 *   work — the audit
 */
static void
check_accounts(audit_work *work)
{
    static NSString *const administrators_row = @"account\tadministrators";
    static NSString *const managed_row = @"account\tmanaged";
    NSString *group = work.probe(@"/usr/bin/dscl", @[ @".", @"-read", @"/Groups/admin", @"GroupMembership" ]);
    NSString *managed = work.probe(@"/usr/bin/profiles", @[ @"status", @"-type", @"enrollment" ]);
    NSMutableArray<NSString *> *others = [NSMutableArray array];
    NSArray<NSString *> *sip = [[work.findings filteredArrayUsingPredicate:
        [NSPredicate predicateWithFormat:@"name BEGINSWITH 'SIP: '"]] valueForKey:@"current"];

    if (![group containsString:@"GroupMembership:"]) {
        miss(work, administrators_row);
        group = @"";
    }
    if (![managed containsString:@"MDM enrollment: "] || [sip containsObject:@"cannot be read"]) {
        miss(work, managed_row);
    }
    for (NSString *word in [group componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]) {
        if (word.length > 0 && ![word hasSuffix:@":"] && ![@[ @"root", NSUserName() ] containsObject:word]) {
            [others addObject:word];
        }
    }
    if (others.count > 0) {
        add(work, administrators_row, others.count > 1 ? issue_medium : issue_low, @"Other accounts are administrators",
            [@"Administrators besides you: " stringByAppendingString:[others componentsJoinedByString:@", "]],
            @"An administrator can become root, read every file and change every setting. Each such account is one more "
             "password that can be guessed or stolen, most of all one that nobody uses any more.",
            @"Find out whose each one is. Your employer’s IT may need theirs: ask before you touch it. For one that is not "
             "needed, turn off “Allow this user to administer this computer” in Users & Groups, or delete it. Accounts made "
             "by management software are often not shown there; “sudo dseditgroup -o edit -d <name> -t user admin” takes the "
             "right away.",
            remedy_settings(page_accounts, @"Opens Users & Groups. Nothing is changed for you: removing an account your "
                                            "employer needs could lock them, or you, out."));
    }
    if ([sip containsObject:@"off"] && [managed containsString:@"MDM enrollment: Yes"]) {
        add(work, managed_row, issue_medium, @"This Mac is managed, and SIP is off",
            @"The Mac is enrolled in an organisation’s device management, and System Integrity Protection is off.",
            @"With SIP off, malware can more easily stop or fool your employer’s security software, and reach their data on "
             "this Mac. It may also be against their rules.",
            @"Ask your IT or security team whether they accept this. If they do, make an exception. If not, turn SIP on, or "
             "use the mods on a Mac of your own.",
            nil);
    }
}

/* ── Files only root can read ───────────────────────────────────────────── */

/*
 * checks_reads — see checks.h.
 */
BOOL
checks_reads(finding *entry)
{
    NSString *path = audit_plain_text(entry.name);

    return [entry.kind isEqualToString:@"file"] && (is_protected(path) || [path isEqualToString:hosts]);
}

/*
 * checks_protected_command — see checks.h.  A line for each file: its path, a
 * tab, and what is in it in base64, so that nothing in a file can pass for
 * another one.
 */
NSString *
checks_protected_command(NSArray<finding *> *findings)
{
    NSMutableString *command = [NSMutableString string];
    NSMutableArray<NSString *> *paths = [NSMutableArray arrayWithObject:sudoers_original];

    for (finding *entry in findings) {
        NSString *path = audit_plain_text(entry.name);

        /* A folder's record has no contents, nor has a file that is gone. */
        if ([entry.kind isEqualToString:@"file"] && is_protected(path) && entry.current != nil &&
            ![entry.current hasPrefix:@"folder"] && ![path containsString:@"\n"] && ![path containsString:@"\t"]) {
            [paths addObject:path];
        }
    }
    for (NSString *path in paths) {
        /* macOS lets crontab read the tables, and not every root program. */
        NSString *read = [path hasPrefix:tabs]
            ? [NSString stringWithFormat:@"crontab -u %@ -l", shared_subprocess_quote([path substringFromIndex:tabs.length])]
            : [@"cat " stringByAppendingString:shared_subprocess_quote(path)];

        [command appendFormat:@"if t=$(set -o pipefail; %@ 2>/dev/null | base64); then printf '%%s\\t%%s\\n' %@ \"$t\"; fi; ", read,
                              shared_subprocess_quote(path)];
    }
    [command appendString:@"true"];
    return command;
}

/*
 * read_protected — what that command printed.
 *
 * Inputs:
 *   printed — the text; nil if it was not run
 *
 * Output: the files' contents by path; nil if it was not run.
 */
static NSDictionary<NSString *, NSString *> *
read_protected(NSString *printed)
{
    NSMutableDictionary<NSString *, NSString *> *files = [NSMutableDictionary dictionary];

    if (printed == nil) {
        return nil;
    }
    for (NSString *line in [printed componentsSeparatedByString:@"\n"]) {
        NSArray<NSString *> *fields = [line componentsSeparatedByString:@"\t"];
        NSData *bytes = fields.count == 2 ? [[NSData alloc] initWithBase64EncodedString:fields[1]
            options:NSDataBase64DecodingIgnoreUnknownCharacters] : nil;

        if (bytes != nil) {
            files[fields[0]] = [[NSString alloc] initWithData:bytes encoding:NSUTF8StringEncoding]
                ?: [[NSString alloc] initWithData:bytes encoding:NSISOLatin1StringEncoding];
        }
    }
    return files;
}

/*
 * key_names — the keys in an authorized_keys file, by their names.
 *
 * Inputs:
 *   lines — the file's lines
 *
 * Output: a line for each: its type and its comment.
 */
static NSString *
key_names(NSArray<NSString *> *lines)
{
    NSMutableArray<NSString *> *names = [NSMutableArray array];

    for (NSString *line in lines) {
        NSArray<NSString *> *words = [line componentsSeparatedByString:@" "];
        NSUInteger type = [words indexOfObjectPassingTest:^BOOL(NSString *word, NSUInteger i, BOOL *stop) {
            return [word hasPrefix:@"ssh-"] || [word hasPrefix:@"ecdsa-"] || [word hasPrefix:@"sk-"];
        }];
        NSArray<NSString *> *comment = type != NSNotFound && words.count > type + 2
            ? [words subarrayWithRange:NSMakeRange(type + 2, words.count - type - 2)] : @[ @"(no name)" ];

        [names addObject:[NSString stringWithFormat:@"%@ %@", type != NSNotFound ? words[type] : @"unknown key",
                                                    [comment componentsJoinedByString:@" "]]];
    }
    return [names componentsJoinedByString:@"\n"];
}

/*
 * check_protected — one file that only root can read.
 *
 * Inputs:
 *   work  — the audit
 *   entry — the finding
 */
static void
check_protected(audit_work *work, finding *entry)
{
    NSString *path = audit_plain_text(entry.name), *text = work.protected[path];
    NSArray<NSString *> *lines = text != nil ? own_lines(text) : nil;
    NSString *shown = text == nil ? unread : [lines componentsJoinedByString:@"\n"];

    if (text != nil && lines.count == 0) {
        return;
    }
    if ([path hasPrefix:tabs]) {
        NSString *user = path.lastPathComponent;
        BOOL root = [user isEqualToString:@"root"];

        add_file(work, entry, root ? issue_medium : issue_low,
                 [NSString stringWithFormat:@"“%@” has scheduled jobs", user], shown,
                 [NSString stringWithFormat:@"cron runs these commands by itself, %@. macOS and most apps use launchd instead, "
                                             "so on a Mac cron is a place where malware hides to come back.",
                                            root ? @"with full rights over the Mac" : @"with all the rights of that account"],
                 @"Read each line: five fields of time, then the command. Make an exception if you or your employer’s "
                  "software set all of them up. To change one, use “crontab -e”, for root “sudo crontab -e”.",
                 text == nil ? nil : remedy_drop_cron(user));
    } else if ([path isEqualToString:sudoers]) {
        NSString *original = work.protected[sudoers_original];
        NSMutableArray<NSString *> *added = [lines mutableCopy];

        [added removeObjectsInArray:original != nil ? own_lines(original) : @[]];
        if (text != nil && added.count == 0) {
            return;
        }
        add_file(work, entry, [shown containsString:@"NOPASSWD"] ? issue_high : issue_medium,
                 @"The rules for sudo are not Apple’s",
                 text == nil ? unread : [@"Lines that Apple’s file does not have:\n" stringByAppendingString:
                                            [added componentsJoinedByString:@"\n"]],
                 @"This file decides who may run commands as root. A line with NOPASSWD lets any program of that user become "
                  "root without asking.",
                 @"If you do not know a line, restore Apple’s file. To take out one line, use “sudo visudo”, which checks "
                  "the file before saving: a mistake in it can keep you from using sudo.",
                 text == nil || original == nil ? nil
                     : remedy_restore(sudoers, sudoers_original,
                                      [@"visudo -cf " stringByAppendingString:shared_subprocess_quote(sudoers_original)],
                                      @"440"));
    } else if ([path hasSuffix:authorized_keys]) {
        NSString *user = path.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent.lastPathComponent;

        add_file(work, entry, issue_medium, [NSString stringWithFormat:@"“%@” can be signed in to with a key", user],
                 text == nil ? unread : [@"Keys that are let in:\n" stringByAppendingString:key_names(lines)],
                 @"Whoever has the other half of one of these keys can sign in to this account over the network without a "
                  "password, whenever Remote Login is on. Attackers add a key of their own to keep their way in.",
                 @"Ask whose each key is: the account may be your employer’s. Take out what nobody can explain. Setting the "
                  "whole file aside ends signing in with any of these keys.",
                 text == nil ? nil : remedy_set_aside(path, [NSString stringWithFormat:@"None of these keys opens the account “%@” any more. If "
                                                                    "your employer uses it to manage the Mac, ask them "
                                                                    "first.", user]));
    } else {
        add_file(work, entry, [shown containsString:@"NOPASSWD"] ? issue_high : issue_medium,
                 [NSString stringWithFormat:@"“%@” adds a rule for sudo", path.lastPathComponent], shown,
                 @"This file gives someone the right to run commands as root. With NOPASSWD, any program that runs as that "
                  "user becomes root without asking.",
                 @"Find out what put it there. Management software does this, and leaves it behind when it is replaced by "
                  "another. If nobody needs it, set it aside.",
                 text == nil ? nil : remedy_set_aside(path, @"The rule stops holding at once: that account can use sudo only as other rules say. "
                                         "If your employer uses it, ask them first."));
    }
}

/* ── Files ──────────────────────────────────────────────────────────────── */

/*
 * is_public_name — whether a name is one that the internet knows, as against
 * one that someone made up for a network of their own.
 *
 * Inputs:
 *   name — the name
 *
 * Output: YES if so.
 */
static BOOL
is_public_name(NSString *name)
{
    static NSSet<NSString *> *own_endings;
    static dispatch_once_t once;

    dispatch_once(&once, ^{
        own_endings = [NSSet setWithArray:@[ @"local", @"internal", @"lan", @"home", @"corp", @"test", @"localhost",
                                             @"localdomain", @"example", @"invalid", @"arpa", @"intranet", @"private" ]];
    });
    return [name containsString:@"."] && ![own_endings containsObject:name.pathExtension.lowercaseString];
}

/*
 * check_hosts — the names that /etc/hosts sends elsewhere.
 *
 * Inputs:
 *   work  — the audit
 *   entry — the file's finding
 */
static void
check_hosts(audit_work *work, finding *entry)
{
    static NSString *const why =
        @"Names in this file are not looked up on the network: the Mac goes to the address given here. Malware uses that to "
         "send you to a false website, or to cut security software off from its maker.";
    NSMutableArray<NSString *> *private_lines = [NSMutableArray array];
    NSString *text = work.probe(@"/bin/cat", @[ hosts ]);

    if (text == nil || [text hasPrefix:@"cat: "]) {
        miss(work, entry.row_id);
        return;
    }
    for (NSString *line in own_lines(text)) {
        NSString *says = [line componentsSeparatedByString:@"#"].firstObject;
        NSMutableArray<NSString *> *words = [[says componentsSeparatedByCharactersInSet:
            NSCharacterSet.whitespaceCharacterSet] mutableCopy];
        NSString *address, *public_name = nil;
        BOOL here;

        [words removeObject:@""];
        address = words.firstObject;
        if (words.count < 2) {
            continue;
        }
        [words removeObjectAtIndex:0];
        here = [address hasPrefix:@"127."] || [address isEqualToString:@"::1"] || [address isEqualToString:@"0.0.0.0"];
        for (NSString *name in words) {
            if (is_public_name(name)) {
                public_name = public_name ?: name;
            }
        }
        if ([words isEqual:@[ @"localhost" ]] || [words isEqual:@[ @"broadcasthost" ]] ||
            (here && public_name == nil)) {
            continue;
        }
        if (public_name == nil) {
            [private_lines addObject:line];
            continue;
        }
        add(work, [NSString stringWithFormat:@"%@\t%@", entry.row_id, line], here ? issue_medium : issue_high,
            [NSString stringWithFormat:here ? @"%@ is blocked in the hosts file" : @"%@ is sent to another address",
                                       public_name],
            [NSString stringWithFormat:@"/etc/hosts has the line:\n%@", line], why,
            here ? @"Blocking advertisements this way is common. If you did not do it, or it is the name of a security product "
                    "or of Apple, take the line out."
                 : @"If you did not add this line, take it out, then change the password of any account you used on that site "
                    "since. To see whose the address is: whois, then the address.",
            remedy_drop_host(line)).path = audit_plain_text(entry.name);
    }
    if (private_lines.count > 0) {
        add_file(work, entry, issue_low, @"The hosts file has names of its own",
                 [private_lines componentsJoinedByString:@"\n"], why,
                 @"These look like names of a private network or a test setup. Take out those you no longer use, with “sudo nano "
                  "/etc/hosts”: whoever gets such an address next receives what you send to that name.",
                 nil);
    }
}

/*
 * check_startup — one startup item.
 *
 * Inputs:
 *   work  — the audit
 *   entry — the finding
 */
static void
check_startup(audit_work *work, finding *entry)
{
    NSString *path = audit_plain_text(entry.name), *name = path.lastPathComponent.stringByDeletingPathExtension;
    startup_item *job = evidence_startup(path);
    BOOL ammonia = [job.program hasPrefix:@"/private/var/ammonia/"];
    BOOL port = [job.program hasPrefix:@"/opt/local/"];

    if (job == nil || (job.compiled && job.signer == signer_unreadable)) {
        miss(work, entry.row_id);
    }
    if (job.program == nil) {
        return;
    }
    if (job.missing) {
        add_file(work, entry, issue_low, [NSString stringWithFormat:@"“%@” starts a program that is gone", name], job.text,
                 @"macOS tries to start it again and again. If something else ever puts a program in that place, it is "
                  "started for you, without a question. It is most often a leftover of an app that was moved or deleted.",
                 @"If you no longer have the app, or have it in another folder, set the startup item aside. The app makes a "
                  "new one if it needs it.",
                 remedy_set_aside(path, @"macOS no longer tries to start it."));
    } else if (job.weak_place != nil) {
        add_file(work, entry, issue_high, [NSString stringWithFormat:@"What “%@” runs as root can be replaced", name],
                 job.text,
                 @"A program without special rights can put another in its place, which then runs as root at the next start. "
                  "That turns a small breach into full control.",
                 @"Get the app again from its maker, who has to fix this, or set the startup item aside.",
                 remedy_set_aside(path, @"It no longer runs, and what belongs to it may stop working."));
    } else if (job.compiled && (job.signer == signer_broken || (job.as_root && job.signer != signer_known &&
                                                                job.signer != signer_own))) {
        NSString *about = ammonia ? @" This is Ammonia, which you installed for the mods; it comes unsigned."
            : [name isEqualToString:@"org.macports.slapd"]
            ? @" This one is a directory server (OpenLDAP) that MacPorts installs with other ports. Few Macs need it."
            : port ? @" MacPorts builds its programs on your Mac or its own servers and does not sign them with a certificate."
            : @"";

        add_file(work, entry, job.signer == signer_broken ? issue_high : ammonia || port ? issue_low : issue_medium,
                 [NSString stringWithFormat:job.signer == signer_broken ? @"What “%@” runs has been altered"
                                                                        : @"“%@” runs an unsigned program as root", name],
                 job.text,
                 [@"It has full rights over the Mac, and nothing proves who made it or that it is still what they made. If it "
                   "were replaced, macOS would run the replacement." stringByAppendingString:about],
                 ammonia ? @"If you use the mods, make an exception. Audit watches the file and tells you when it changes. If "
                            "you gave them up, set it aside."
                 : port ? @"If you do not know what you need it for, set it aside: “sudo port unload <port>” is MacPorts’ own way. "
                           "Otherwise make an exception; Audit tells you when the item changes."
                 : @"Find out what installed it. If you cannot, set it aside.",
                 remedy_set_aside(path, ammonia ? @"The mods no longer load after the next restart."
                                                : @"It no longer runs, and what belongs to it may stop working."));
    }
}

/*
 * check_app — who made an app.
 *
 * Inputs:
 *   work  — the audit
 *   entry — the finding
 */
static void
check_app(audit_work *work, finding *entry)
{
    NSString *path = audit_plain_text(entry.name), *name = path.lastPathComponent.stringByDeletingPathExtension;
    signer_kind signer;
    NSString *signature = evidence_signer(path, &signer);
    remedy *cure = remedy_discard(path, @"The app goes to the Trash; its settings and files stay.");

    if (signer == signer_unreadable) {
        miss(work, entry.row_id);
    } else if (signer == signer_broken) {
        BOOL claude = [name isEqualToString:@"Claude Code URL Handler"];

        add_file(work, entry, claude ? issue_low : issue_high, [NSString stringWithFormat:@"“%@” was altered", name], signature,
                 [@"The app is not as its developer signed it. Either it was damaged, or something was put into it."
                     stringByAppendingString:claude ? @" Claude Code makes this small app itself, to open its links, out of a "
                                                       "signed one. That breaks the signature, and is the likely reason."
                                                    : @""],
                 claude ? @"Move it to the Trash: Claude Code makes a new one when it needs it. Or make an exception."
                        : @"Do not open it. Move it to the Trash and get it again from its developer.",
                 cure);
    } else if (signer == signer_unsigned || signer == signer_nobody || signer == signer_unknown) {
        add_file(work, entry, issue_medium, [NSString stringWithFormat:@"Nothing proves who made “%@”", name], signature,
                 @"Developers known to Apple sign their apps, so that you can see who made one and that it was not altered. "
                  "Here anyone could have made this copy, or changed it on the way to you. It matters most for an app with "
                  "permissions such as Accessibility, which sees what you type.",
                 @"If you built it, or got it from its official page, make an exception. Audit then tells you when it changes. "
                  "If you are not sure, move it to the Trash and get it again from there.",
                 cure);
    }
}

/*
 * check_file — one finding that is a file.
 *
 * Inputs:
 *   work  — the audit
 *   entry — the finding
 */
static void
check_file(audit_work *work, finding *entry)
{
    NSString *path = audit_plain_text(entry.name);
    BOOL systems = [path hasPrefix:@"/Library/"] || [path hasPrefix:@"/private/etc/"] || [path hasPrefix:@"/private/var/"];
    NSString *permissions_row = [entry.row_id stringByAppendingString:@"\tpermissions"];
    signer_kind signer;

    if ([entry.current hasPrefix:@"cannot"]) {
        miss(work, permissions_row);
    }
    if (systems && [entry.current containsString:@"mode "] && !evidence_only_root(entry.current) &&
        ![entry.current containsString:@"link to"]) {
        add(work, permissions_row, issue_high,
            [NSString stringWithFormat:@"Others than root can change “%@”", path.lastPathComponent],
            [NSString stringWithFormat:@"%@\n%@", path, audit_plain_text(entry.current)],
            @"macOS trusts this file, or runs it as root. Whoever can change it can have the Mac do anything.",
            @"Give it to root, and take the right to write away from everyone else.",
            remedy_run(@"Correct Permissions",
                       [NSString stringWithFormat:@"chown root:wheel %1$@ && chmod go-w %1$@", shared_subprocess_quote(path)],
                       @"The file belongs to root, and only root can change it. What is in it stays the same.")).path = path;
    }
    if (is_protected(path)) {
        if (![entry.current hasPrefix:@"folder"]) {
            check_protected(work, entry);
        }
    } else if ([path isEqualToString:hosts]) {
        check_hosts(work, entry);
    } else if ([path.pathExtension isEqualToString:@"plist"] && [path containsString:@"/Library/Launch"]) {
        check_startup(work, entry);
    } else if ([path hasSuffix:@"/com.apple.security.libraryvalidation.plist"]) {
        if ([preference(work, path.stringByDeletingPathExtension, @"DisableLibraryValidation",
                        entry.row_id) isEqualToString:@"1"]) {
            add_file(work, entry, issue_medium, @"Apps load libraries from anyone", @"DisableLibraryValidation = 1",
                     @"An app normally loads only libraries by Apple or by its own developer. With this set, it loads any, "
                      "and a malicious one gets the app’s permissions.",
                     @"Ammonia sets this, for its tweaks to load. If you use the mods, make an exception. If you gave them up, "
                      "set the file aside and restart.",
                     remedy_set_aside(path, @"After a restart, apps load only libraries by Apple or their own developer. The "
                                             "mods stop working."));
        }
    } else if ([path hasPrefix:@"/Library/PrivilegedHelperTools/"] && ![entry.current hasPrefix:@"folder"]) {
        NSString *signature = evidence_signer(path, &signer);

        if (signer == signer_unreadable) {
            miss(work, entry.row_id);
        } else if (signer != signer_known && signer != signer_own) {
            add_file(work, entry, signer == signer_broken ? issue_high : issue_medium,
                     [NSString stringWithFormat:@"Nothing proves who made the helper “%@”", path.lastPathComponent], signature,
                     @"Apps put programs here that run as root for them. One without a developer’s signature could be anyone’s.",
                     @"Find out which app it belongs to. If you cannot, set it aside.",
                     remedy_set_aside(path, @"It can no longer be started, and the app it belongs to may ask to install it "
                                             "again."));
        }
    }
}

/* ── The audit ──────────────────────────────────────────────────────────── */

/*
 * checks_tool — see checks.h.
 */
checks_probe
checks_tool(void)
{
    return ^NSString *(NSString *tool, NSArray<NSString *> *arguments) {
        NSString *errors = nil;
        BOOL late = NO;
        NSString *printed = shared_subprocess_run(tool, arguments, nil, tool_timeout, nil, &errors, &late, NULL);

        return late ? nil : [printed stringByAppendingString:errors ?: @""];
    };
}

/*
 * checks_run — see checks.h.
 */
NSArray<issue *> *
checks_run(NSArray<finding *> *findings, NSString *protected, checks_probe probe,
           NSArray<NSString *> **unseen)
{
    audit_work *work = [[audit_work alloc] init];
    NSArray<void (^)(void)> *others;

    work.findings = [findings filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"current != nil"]];
    work.protected = read_protected(protected);
    work.probe = probe;
    work.issues = [NSMutableArray array];
    work.unseen = [NSMutableArray array];
    others = @[ ^{ check_preferences(work); }, ^{ check_services(work); }, ^{ check_listeners(work); },
                ^{ check_accounts(work); } ];
    dispatch_apply(work.findings.count + others.count, DISPATCH_APPLY_AUTO, ^(size_t i) {
        @autoreleasepool {
            finding *entry = i < work.findings.count ? work.findings[i] : nil;

            if (entry == nil) {
                others[i - work.findings.count]();
            } else if ([entry.kind isEqualToString:@"setting"]) {
                check_setting(work, entry);
            } else if ([entry.kind isEqualToString:@"app"]) {
                check_app(work, entry);
            } else if ([entry.kind isEqualToString:@"file"]) {
                check_file(work, entry);
            }
        }
    });
    *unseen = work.unseen;
    return work.issues;
}
