# Sparrow user guide

Installing is in the [README](../README.md), building in [BUILD.md](BUILD.md).

- [How it decides](#how-it-decides)
- [The menu bar item](#the-menu-bar-item)
- [Questions](#questions)
- [The rules window](#the-rules-window)
- [Making a rule](#making-a-rule)
- [Importing, exporting, cleaning up](#importing-exporting-cleaning-up)
- [Settings](#settings)
- [When Sparrow is not running](#when-sparrow-is-not-running)
- [Where things are](#where-things-are)
- [What differs from LuLu](#what-differs-from-lulu)
- [Trouble](#trouble)

## How it decides

macOS hands each new outgoing connection to Sparrow's network extension,
which allows it, blocks it, or has Sparrow ask. The first of these that
applies decides:

1. Block mode: blocked, unless the allow list has the address.
2. The block list, then the allow list.
3. A connection to this Mac itself, if the setting allows those.
4. A rule. DNS look-ups by macOS get through a rule that blocks, if the
   setting allows them.
5. Passive mode's answer.
6. DNS look-ups, Apple's programs, programs already installed and the iOS
   Simulator, if the settings allow them.
7. Your answer to a question. The connection waits for it.

While another user is logged in on the screen than the one Sparrow runs for,
nothing is checked.

Sparrow sees connections, not their contents.

## The menu bar item

The sparrow is in full color while the firewall is on, and pale while it is
not. Its menu has:

| Item | What it does |
|---|---|
| the first line | what state the firewall is in |
| What Went Wrong… | why it did not start, if it did not |
| Turn Firewall On / Off | the filter; the extension stays installed |
| Show Rules (⌘0), Add Rule… (⌘N) | the rules window |
| Profile | switches to another profile |
| Settings… (⌘,), About Sparrow | |
| Quit Sparrow (⌘Q) | turns the firewall off, after asking |

The shortcuts work while a Sparrow window is in front.

## Questions

![A question](images/alert.png)

| Line | What it is |
|---|---|
| Address | the IP address, with its name when only the address was known |
| Port | the port and protocol |
| Program | the program's file |
| Arguments | what it was started with |
| Process | its process number, and the programs that started it |
| Signed by | whose certificate the program carries |

**Rule for** is what the answer covers: all the program's connections, this
address and port only, or the program and whatever it starts. **Holds** is
for how long: always, this once, until the program quits, or for some
minutes. Both start as you last left them.

**Look up on VirusTotal** opens your browser at VirusTotal's page for the
program's SHA-256. The program itself is not sent. Settings can remove the
link.

- One question shows at a time; the title says how many wait.
- The window does not take the keyboard, and Return does not answer it, so
  that you cannot allow something by typing.
- A program whose file was deleted after it started can only get a rule that
  ends when it quits.

## The rules window

The sidebar has the kinds of rule and how many there are:

| Kind | Where they come from |
|---|---|
| Last 24 Hours | any rule made since yesterday |
| Made by You | answers to questions, and rules you added |
| Passive Mode | made in passive mode, or while nobody could be asked |
| Already Installed | programs that were there before Sparrow |
| Apple Programs | Apple's own |
| Needed by macOS | without these, parts of macOS stop working; changing one asks first |

Hold the pointer over a rule for the program's path, how the address is
matched and when the rule ends. Rules that are switched off are grey.

| Command | Shortcut |
|---|---|
| Edit Rule… | ⌘E, Return or a double-click |
| Disable / Enable Rule | |
| Delete Rule | ⌘⌫ |
| Program Details | ⌘I |
| Show Program in Finder | |
| Find… | ⌘F |
| Hide / Show Sidebar | ⌃⌘S |

Disabling and deleting apply to every selected rule. A search finds rules
that have all its words, in any column or in the path.

## Making a rule

| Field | What to type |
|---|---|
| Program | a program's path; an app, which means its main program; a folder, which means everything in it; or `*` for every program |
| Address | nothing for any address; a host or an IP address; a range (`10.0.0.0/8`); a pattern in which `*` stands for anything (`*.example.com`); or a regular expression, with the box ticked |
| Port | nothing for any port, or a number from 1 to 65535 |
| Action | Allow or Block |

An address has no `https://` and no path. Editing a rule replaces it, so it
becomes one made by you, created now.

## Importing, exporting, cleaning up

In the **Rule** menu:

- **Export Rules…** writes your own rules or all of them to a JSON file.
  Rules that end with a process are left out. The format is LuLu's.
- **Import Rules…** reads such a file. If every rule in it was made by a
  user, it replaces the rules made by you; otherwise it replaces all rules.
  It asks first.
- **Clean Up Rules…** deletes rules whose program is gone from the disk, and
  expired ones. Connect external disks first: a program on one that is
  missing counts as gone.

## Settings

Everything but **Start at login** belongs to the profile in use, and can be
changed only while the firewall is on.

**Allowed** — what connects without a question: Apple's programs, programs
already installed, DNS look-ups, connections to this Mac itself, and apps in
the iOS Simulator. [How it decides](#how-it-decides) has their place among
the rules. Apple's tools that can run or fetch anything for others, such as
`curl` and the script interpreters, still bring a question.

**Modes** — *Passive mode* never asks: the rules apply, and every other
connection is allowed or blocked, as you choose, with a rule made of it if
you like. *Block mode* blocks everything but what the allow list has. Only one
of the two can be on.

**Lists** — a block list and an allow list, for every program. A list is a
text file with a host name or an IP address on each line; lines that start
with `#` are skipped. A name covers itself and itself after `www.`, no other
names under it.
A list at an `https://` address is read again daily, and a file when it
changes. The extension reads the list as root, so it can read any file you
choose.

**Profiles** — each has its own rules and settings. A new one starts with the
settings in use and only the rules macOS needs, and is used at once.

**General** — start at login, hide the menu bar icon (open Sparrow again to
see its rules), remove the VirusTotal link, and uninstall.

## When Sparrow is not running

- **After Quit** the firewall is off and nothing is checked.
- **Before it has started, or if it ends some other way** (you log out, it
  crashes) the filter stays on. Rules still apply. A connection that would
  need a question is allowed, and its program gets a rule. Sparrow says so
  when it is back and offers those rules, under **Passive Mode**.

## Where things are

| What | Where |
|---|---|
| Rules, settings, profiles | `/Library/Application Support/Hermit OS/Sparrow/`, owned by root |
| Window sizes | the preferences domain `io.camb.hermit.sparrow` |
| Log | `log stream --predicate 'subsystem == "io.camb.hermit.sparrow"'` |

## What differs from LuLu

Left out: the update check, translations, the separate network monitor, and
the option that stops other programs from ending LuLu, which needs an
entitlement tied to its makers. New: the interface, the queue of questions,
and a time limit in minutes.

## Trouble

- **"macOS does not accept the network extension's signature"**: SIP is on, or
  Sparrow was built without its certificate. Run `csrutil status`, and `make
  cert` before `make install`.
- **"macOS loads the network extension only while Sparrow is in the
  Applications folder"**: use the copy `make install` puts there, or run
  `systemextensionsctl developer on`.
- **It waits for approval**: allow the extension in System Settings (see the
  README).
- **It does not answer**: turn the firewall on again, then restart the Mac.
  `systemextensionsctl list` shows whether macOS runs the extension.
- **A Mac managed by an organization** can refuse extensions that it has not
  approved. Only its administrator can change that.
