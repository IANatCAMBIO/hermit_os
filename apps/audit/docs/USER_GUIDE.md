# Audit user guide

Installing is in the [README](../README.md), building in [BUILD.md](BUILD.md).

- [The menu bar](#the-menu-bar)
- [The window](#the-window)
- [The System Baseline](#the-system-baseline)
- [Changes, and Activity](#changes-and-activity)
- [The security audit](#the-security-audit)
- [Asking Claude](#asking-claude)
- [What is compared](#what-is-compared)
- [What is told as it happens](#what-is-told-as-it-happens)
- [Settings](#settings)
- [The setup checklist](#the-setup-checklist)
- [Keyboard shortcuts](#keyboard-shortcuts)
- [What it costs](#what-it-costs)
- [Where things are kept](#where-things-are-kept)
- [What Audit cannot do](#what-audit-cannot-do)
- [When something is wrong](#when-something-is-wrong)

## The menu bar

| Eye | Meaning |
|---|---|
| alone | everything is as in the System Baseline |
| with ⚠️ and a number | that many changes since |
| with ⚠️ alone | the baseline was altered or removed |
| with `?` | there is no baseline yet |
| with `…` | the first look is not done |
| dimmed, with ⚠️ | Audit cannot see: the helper is not running, or the database cannot be read |

A click shows or hides the window; a right click opens a menu. Closing the
window leaves Audit running.

## The window

- **Baseline**: the state of the Mac that you accepted.
- **Changes**: what differs from it now.
- **Activity**: what the helper has heard of, the latest first.
- **Findings**: what a [security audit](#the-security-audit) found, the changes
  among it.

Audit opens at Changes if there are any, else at Baseline.

In Baseline and Changes, select an item to read about it: the advice, if you
asked for it, its full value, and what Audit can tell of it by itself:

- **Who signed it, by name.** macOS has checked the name of a developer known
  to Apple. That, and not the ten-character team ID, is what to judge: Slack
  should be signed by Slack Technologies.
- **Whether it is Apple's original**, for a file in `/etc`. macOS keeps a copy
  of each on its sealed volume. An older file that an upgrade left in place
  differs too.
- **What a startup item runs**, who signed that program, whether it is still
  there, and whether someone other than root can change what runs as root.
- **When the file was last written.**

The buttons over a list do what there is to do with it. **Check Now** and the
other commands are in the menus; a right click on a row has those for it.

Double-click a file to show it in Files. **Copy Details** copies the selected
rows with their full values. Search covers the list that is shown.

## The System Baseline

The baseline is every item in the table [below](#what-is-compared) as it was when
you accepted it. Until there is one, the Baseline tab lists the Mac as it is
now, which is what the baseline would be. Look through it, or have Claude do so,
and click **Establish Baseline…**.

From then on the tab lists the baseline itself, not what is there now.
**Re-establish Baseline…** replaces it with the Mac as it is now. Do that:

- after changes you made or can explain, such as a tweak, a macOS update, or an
  app that adds a startup item: it empties Changes
- when you like: it also takes in apps you installed since, which do not count
  as changes

It takes in everything, not only the rows selected. If you did not make a change
and cannot explain it, do not re-establish the baseline.

The signature is made by a key that never leaves this Mac's Secure Enclave,
and that it uses only when you confirm. The first baseline makes the key, and
the helper then trusts that one alone. Only root can make it trust another:
`make forget-key`, after which you quit Audit and open it again.

## Changes, and Activity

| | Changes | Activity |
|---|---|---|
| answers | what is different now? | what happened, when, and which program did it? |
| comes from | comparing the Mac with the baseline | what the kernel reports as it happens |
| an item goes when | it is put back, or you re-establish the baseline | never; the log is limited in size |
| shows alone | what changed while the helper was not running | what leaves no trace in a file or setting, such as code put into a running program; a file changed and put back |

So a file someone wrote is in both: Changes says that it still differs, and
Activity which program wrote it.

## The security audit

Changes tells you what is *different*. An audit also tells you what is *weak*,
even if it was so when you established the baseline. It runs only when you want
it to: click **Run Audit** in Findings. It takes a few seconds.

Every change since the baseline is a finding too, either as one of its own or as
"Changed since the baseline" in the one that is about the same item. These keep
up with the Changes tab by themselves, and go when you re-establish the baseline.
The rest is as the audit found it: a line over the list tells you when something
changed since and it is worth running again.

macOS asks for an administrator's password, to read the `sudo` rules, scheduled
jobs and sign-in keys that only root can. If you click Cancel the audit goes on,
and lists those files as not read. For five minutes macOS does not ask again.

| Looked at | A finding when |
|---|---|
| SIP, how the Mac starts, the system volume | a part of SIP is off, any macOS may start, the seal is broken, there are boot arguments, or the Mac is managed by an organisation while SIP is off |
| Settings | Gatekeeper, FileVault, the firewall, the screen lock or security updates are off; automatic login or the guest account is on |
| Ways in | Remote Login, Screen Sharing or File Sharing is on; a program waits for connections from other devices; an account can be signed in to with an SSH key |
| Accounts | someone else is an administrator; the `sudo` rules are not Apple's; there are scheduled jobs |
| `/etc/hosts` | it sends a name elsewhere |
| Startup items | the program is missing, altered, or runs as root with no signer or where others could replace it |
| Apps | the signature is broken, or there is no signer |
| Files only root should change | others can |
| The System Baseline | anything differs from it |
| Library validation, privileged helpers | it is off; one has no developer's signature |

Select a finding to read what was found, **why it could be a problem**, **how to
fix it**, and what its button does. Severity says how much harm it could do, not
how likely that is.

### From one audit to the next

An audit lists everything the one before did, or more. A finding goes only when
it was resolved: when an audit looked at that very thing, and the problem was no
longer there. The line over the list then names what was resolved. That holds
after you quit Audit too.

| What happens | The finding |
|---|---|
| a tool of macOS fails, or takes too long | stays, marked "Not looked at this time" |
| you give no password | a file that is unchanged since it was read keeps its finding, until you quit Audit; any other is listed as not read |
| the baseline cannot be read, or was altered | changes already listed stay |
| Claude judges the same item more mildly than before | stays. Make an exception if you agree with the milder view |
| an item Claude raised changes | stays until you ask Claude again |
| you fix it, quit the program that listens, delete the app, or accept a change into the baseline | goes |

After a restart of Audit, a finding that could not be looked at has no button
until an audit sees it again.

### Fixing

The first button does it, once you confirm; then the audit runs again. If the
finding is still there, you are told.

| Button | What it does | To undo it |
|---|---|---|
| Turn On, Turn Off, Correct Permissions | changes that one setting or file | in System Settings, for most |
| Remove This Line, Remove These Jobs, Restore Apple's Original | changes the file | a copy of the old one is set aside |
| Set Aside | moves the file away, and stops it if it is a startup item | move it back |
| Move to Trash | for your own files and apps | put it back from the Trash |
| Open System Settings | shows the page; the change is yours to make | |
| Copy Command | for SIP and what goes with it, which macOS lets nobody change but you, in Recovery; and for the boot arguments, in Terminal | |

What is set aside is in `/Library/Application Support/Hermit OS Audit Set Aside`,
in a folder for each time. Only root can open it: `sudo ls -R` shows what is
there.

A finding with no button is one where Audit cannot know what is right, such as
whether your employer accepts a Mac with SIP off.

A fix is a change like any other: it appears in **Changes** until you
re-establish the baseline.

### Exceptions

**Make Exception** says that a finding is as it should be. It then goes to the
end of the list in grey and is no longer counted, but it stays: exceptions are
not signed as the baseline is, so another program could add one, and you should be
able to see it. **Remove Exception** takes it back.

An exception holds for exactly what was found. If the file, the setting or the
app's signer changes, the finding is open again.

### Claude's view

**Ask Claude…** does two things, in about a minute: it says of each open finding
what it means on this Mac, and it goes through the rest of the baseline.
What it thinks deserves a look is added to the list as "Claude would look at…",
with why and how to fix it, but without a button. Every button is Audit's own;
Claude never provides what it does.

Sent to Claude, besides what is listed [below](#asking-claude): what the
findings say. That includes lines of the hosts file, the `sudo` rules and
the scheduled jobs, and the names of accounts and sign-in keys. Your user name is
not sent, nor are the keys. What looks like a password is replaced by `<hidden>`,
but not every form can be recognised (`-psecret` is not): look through your
scheduled jobs first if one may hold a password. Exceptions are not
sent, unless what they were made for has changed since.

## Asking Claude

This is about **Baseline** and **Changes**; for an audit see
[above](#claudes-view).

**Ask Claude…** has Claude Code go through the list that is shown. It uses your own Claude
Code and account, and takes about 20 seconds for 150 items.

The **Advice** column then says what each item is. Orange means only you can
know whether it is right, or that a setting could be safer; red means it looks
tampered with or dangerous. Click the column's title to sort by it.

| Sent to Claude | Not sent |
|---|---|
| each item's name and place, its permissions and owner, its signer | what is in the files, and their hashes |
| the values of the settings | your user name, and the path of your home folder |
| the program a startup item runs; for a shell or another interpreter also the first 200 characters of its command | any other program's arguments |
| what Audit found out, as listed [above](#the-window) | files of `/etc` that are Apple's originals, and folders only root can change, unless they changed since the baseline: Audit is sure of those by itself |

- **It is an opinion, and can be wrong.** It accepts nothing into the baseline, and Claude is
  given no tools: it can only answer.
- It judges names and signers, not contents. Where that is not enough, it gives
  you a command to look for yourself.
- An item's own name could be written to mislead it. Claude is told to be
  suspicious of that, which helps but is no guarantee.
- Advice holds for the value it was given on, and is forgotten when Audit quits.
  What Claude raised in an audit is kept.

## What is compared

At launch, once an hour, and a few seconds after a watched file changed:

| Kind | What | Told of |
|---|---|---|
| Setting | each part of SIP, whether only a sealed macOS starts, the system volume's seal, boot arguments, Gatekeeper, FileVault, the firewall | any difference |
| File | Ammonia and its tweaks; the library validation setting; `/Library/LaunchDaemons`, `LaunchAgents`, `PrivilegedHelperTools` and sign-in plug-ins; `cron` tables; `sudoers`, `pam.d`, `ssh`, `hosts`, `synthetic.conf` and shell startup files in `/etc`; in each home folder `Library/LaunchAgents`, the shells' startup files and `.ssh`'s `authorized_keys` and `config`; the key the helper trusts | new, gone, or another content, mode or owner |
| App | the apps in `/Applications` and in each home folder's `Applications` | another signer, or a broken signature. New and deleted apps are not told of |
| Program | running system extensions: the firewall's and security products' | one that no longer runs |

An app is checked by its main program's signature, not by its other files. A
sign-in plug-in is one row, compared by its signer in the same way. An app with
no certificate is compared by its code's hash, so each update of it is a
change.

The sealed system volume is not hashed: macOS verifies it itself.

## What is told as it happens

This needs SIP off and Full Disk Access for the helper.

| Event | Told when |
|---|---|
| File changed | a file in the table above was written, moved, deleted, or given another mode or owner. In Activity only; the comparison that follows says whether it is still different |
| Protected file changed | something other than macOS changed `/Library/Apple`, system extensions, privacy permissions, configuration profiles, or security policy. SIP would have refused it |
| Library injected | a program was started with `DYLD_INSERT_LIBRARIES`, unless it names only Ammonia's libraries |
| Thread injected | a program started a thread in another one |
| Debugger attached | a program attached to another as a debugger |
| Startup item added | macOS registered something that starts by itself |
| Privacy permission | a permission was changed (macOS 15.4 and later) |
| Gatekeeper overridden | an app macOS had refused was opened (macOS 15 and later) |
| Profile installed, Kernel extension, Malware found | as they say |
| Events missed | the kernel was sending more than the helper could take |

All but the first also bring a notification. The same event is told once a
minute at most.

Not every event is an attack. Developer tools attach debuggers, and Ammonia
starts a thread in `launchd` at each start of the Mac.

## Settings

- **General ▸ Start Audit at login**: off at first.
- **General ▸ Notify me of changes and events**: on at first.
- **Setup**: the checklist, also at **Audit ▸ Check Setup…** and in the menu
  bar item's menu.

## The setup checklist

Each step is looked at anew when you open the list, come back to it from
another app, or click **Check Again**. A step that is not done says what to do,
most with a button for it. Looking changes nothing.

| Step | Done when |
|---|---|
| Signing certificate | Audit's own signature is intact, and its certificate is trusted for code signing and has not expired |
| Helper installed | the helper and its launchd job are there, only root can change them, and the helper is signed with the same certificate as Audit and is of the same build |
| Helper running | Audit is connected to it |
| Full Disk Access for the helper | macOS is sending it events: tried, not looked up |
| Touch ID or password, and the database | macOS can ask you for one of them, and the shared database can be read |
| System Baseline established | there is a baseline with a valid signature. Changes since do not matter here |
| Notifications | macOS shows Audit's |
| Start at login | it is switched on |

An orange triangle is something Audit needs, a blue mark a suggestion, and a
dotted circle a step that waits for an earlier one.

## Keyboard shortcuts

| Shortcut | |
|---|---|
| ⌘1, ⌘2, ⌘3, ⌘4 | Baseline, Changes, Activity, Findings |
| ⇧⌘U | Run Security Audit |
| ⌘E | Make Exception, Remove Exception |
| ⇧⌘A | Establish Baseline, Re-establish Baseline |
| ⌘R | Check Now |
| ⇧⌘R | Show in Files |
| ⇧⌘C | Copy Details |
| ⌘F | Search |

## What it costs

Measured on an Apple silicon Mac with 35 apps: the first comparison after the
helper starts takes about 7 seconds, as it checks every app's signature; later
ones take 0.3 seconds, as only apps that changed are checked again. In between,
neither program has a timer running. The kernel picks the file events out
itself; the helper is also told of each program that starts, to look at its
environment.

SHA-256 is used because Apple silicon computes it in hardware: 2.2 GB/s
against 0.65 GB/s for MD5, which can also be forged.

## Where things are kept

| What | Where |
|---|---|
| the System Baseline, signed | `audit_baseline` in the shared database's `shared_settings` |
| the key, wrapped by the Secure Enclave | `audit_key`, beside it |
| the exceptions, a fingerprint and a time each | `audit_exceptions`, beside it |
| what the last audit found, for the next to miss none of it | `audit_memory`, beside it, unsigned. Without what is in files only root can read |
| what a fix took away | `/Library/Application Support/Hermit OS Audit Set Aside` |
| the helper | `/Library/PrivilegedHelperTools/io.camb.hermit.audit.helper`, started by `/Library/LaunchDaemons/io.camb.hermit.audit.helper.plist` |
| the key the helper trusts | `/Library/Application Support/Hermit OS Audit/approval_key` |
| the log | `events.log` there; at 1 MB a new one is started and one old one kept |
| what went wrong with a question to Claude | `~/Library/Logs/Audit` |

Any program you run can write to the shared database. That is why the baseline
is signed, and why the key it is checked against lies where only root
can write.

## What Audit cannot do

- **An audit is no proof.** It knows the weaknesses in the table above. A Mac
  without findings can still have malware on it.
- **It prevents nothing.** By the time you are told, it has happened.
- **It cannot be trusted against root.** With SIP off, a program running as
  root can stop the helper, replace it, or alter what it says. You are told
  when the helper stops, but silence is not proof.
- **The app itself can be tampered with.** With SIP off, a program running as
  you can put code into Audit and have it show you something false. The helper's
  log is out of its reach.
- **It does not see every injection.** A program that writes into another's
  memory without starting a thread or attaching as a debugger is not noticed,
  nor are the other `DYLD_` variables.
- **An old baseline can be put back.** It has a valid signature, so it is
  accepted; differences from it are then shown as changes.
- **It does not watch the network.** [Sparrow](../../sparrow/README.md) does.

## When something is wrong

**Audit ▸ Check Setup…** finds most of these.

- **"The helper is not running"**: run `make install-helper`. `sudo launchctl
  print system/io.camb.hermit.audit.helper` says why it does not start.
- **"The helper needs Full Disk Access"** though it has it: remove it from the
  list, add it again, and click **Check Now**.
- **"Not every item was looked at"**, or **"Claude did not look at everything"**: run `claude` in Terminal to see whether it
  is signed in. `~/Library/Logs/Audit/claude-review.log` says what went wrong.
  The advice there is so far is kept.
- **"The System Baseline was altered or removed"**: if you restored or
  replaced the database, look through **Baseline** and establish it again. If the
  key is gone with it, first run `make forget-key`, quit Audit and open it
  again. If you did neither,
  something else did.
