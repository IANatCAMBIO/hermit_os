# Sparrow user guide

Installing is in the [README](../README.md), building in [BUILD.md](BUILD.md).

- [How it decides](#how-it-decides)
- [The menu bar item](#the-menu-bar-item)
- [The connections window](#the-connections-window)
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
5. Passive mode's answer. The same DNS look-ups get through if it blocks.
6. DNS look-ups, Apple's programs, programs already installed and the iOS
   Simulator, if the settings allow them.
7. Your answer to a question. The connection waits for it.

While another user is logged in on the screen than the one Sparrow runs for,
nothing is checked.

Sparrow sees connections, not their contents.

## The menu bar item

The sparrow is in full color while the firewall is on, and pale while it is
not. A click shows or hides the connections window. A right click, or a click
with ⌃ held, opens a menu:

| Item | What it does |
|---|---|
| the first line | what state the firewall is in |
| What Went Wrong… | why it did not start, if it did not |
| Turn Firewall On / Off | the filter; the extension stays installed |
| Show Connections (⌘1) | the connections window |
| Show Rules (⌘0), Add Rule… (⌘N) | the rules window |
| Profile | switches to another profile |
| Settings… (⌘,), About Sparrow | |
| Quit Sparrow (⌘Q) | turns the firewall off, after asking |

The shortcuts work while a Sparrow window is in front. While one is open
Sparrow is in the Dock too.

## The connections window

It lists the programs that are connected to other machines and, under each,
where to. An app's helpers count as the app. Connections of one program to
the same port of the same address are one row.

| Column | What it is |
|---|---|
| State | 🟢 something was received or sent in the last 15 seconds; 🔴 open but quiet; 🪦 closed |
| Open | how many connections are open |
| Received, Sent | bytes since each connection was made, even if that was before the window opened |
| Last Active | when bytes last moved; – if not since the window opened |

- **It reads only while it is open**, every two seconds, and starts anew each
  time. Closed connections stay in the list until you close the window or
  choose **View ▸ Remove Closed Connections** (⌘K). One that begins and ends
  between two readings is missed.
- **Only outgoing connections** are shown: not those that come in to a program
  that listens, and none within this Mac.
- **Proxied** under *Sent* means that a proxy on this Mac, such as a security client,
  carries the connection. macOS does not count what the program sent then, and
  "174 KB +" is a sum with such a part missing. The proxy's own connections are
  listed under its name.
- **Pause** stops reading and keeps the list. A right click on a column's
  title chooses the columns; one on a row has **Copy Address** and **Show
  Program in Files**. A search looks in programs, addresses, ports and
  the names looked up.
- "This version of macOS lists its connections in a way Sparrow cannot read"
  can follow an update of macOS: the layout of the kernel's list is not
  documented, so Sparrow checks it and shows nothing rather than wrong numbers.

The inspector at the right (⌥⌘I) has more on the selected row. Selecting a
connection asks your DNS server for the address's name. Two more things are
looked up only when you click, as they tell others about it:

| Button | Who is told what |
|---|---|
| Show on Map | [ip-api.com](https://ip-api.com) gets the address, over plain HTTP, and Apple the map's area. The place is a rough one. |
| Summarize with Claude | Anthropic gets the program, the address and its name, the port, the amounts and, if you have looked it up, the place, through your own [Claude Code](https://claude.com/claude-code), which has to be installed. This Mac's name and address are left out. It is Claude's guess, not a finding. |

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

**A red box, "Known malicious address"**, means that the address is on a public
list of those used for attacks and abuse: "IPQS Abusive IP List", from
AlienVault's Open Threat Exchange. An address can be on it by mistake or have a
new owner, and one that is not on it can still be harmful. Only questions warn:
a connection that a rule allows is not checked. **Settings ▸ Lists** turns it
off.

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
| Show Program in Files | |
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

Everything but **Start at login** and the warning about malicious addresses
belongs to the profile in use, and can be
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
*Warn about known malicious addresses* is on at first. Sparrow downloads that
list once a day and searches its copy, so no address is sent. Without a
connection it goes on with the last one. **Sparrow asks about itself too**: the
first download brings the question "Sparrow wants to connect to
otx.alienvault.com". Until you allow it there is no list and no warning. It
waits ten minutes for the answer; after that, **Update Now** tries again. *Show
on Map* can bring such a question as well.

**Profiles** — each has its own rules and settings. A new one starts with the
settings in use and only the rules macOS needs, and is used at once.

**General** — start at login, hide the menu bar icon (open Sparrow again to
see its window), remove the VirusTotal link, and uninstall.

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
| Window sizes, the warning's switch | the preferences domain `io.camb.hermit.sparrow` |
| The list of malicious addresses | `~/Library/Caches/io.camb.hermit.sparrow/threat_list.plist` |
| Connections | nowhere: they are forgotten when the window closes |
| Log | `log stream --predicate 'subsystem == "io.camb.hermit.sparrow"'` |

## What differs from LuLu

Left out: the update check, translations, and
the option that stops other programs from ending LuLu, which needs an
entitlement tied to its makers. New: the interface, the connections window in
place of a separate network monitor, the warning about malicious addresses,
the queue of questions, and a time limit in minutes.

## Trouble

- **"macOS does not accept the network extension's signature"**: SIP is on, or
  Sparrow was built without its certificate. Run `csrutil status`, and `make
  cert` before `make install`.
- **"macOS loads the network extension only while Sparrow is in the
  Applications folder"**: use the copy `make install` puts there, or run
  `systemextensionsctl developer on`.
- **It waits for approval**: allow the extension in System Settings (see the
  README).
- **"The network extension has stopped"**: Sparrow starts it again by itself
  once, and says this if it stops again within a minute. Turn the firewall on
  again.
- **It does not answer**: turn the firewall on again, then restart the Mac.
  `systemextensionsctl list` shows whether macOS runs the extension.
- **A Mac managed by an organization** can refuse extensions that it has not
  approved. Only its administrator can change that.
