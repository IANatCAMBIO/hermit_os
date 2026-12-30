# Shepherd user guide

Installing is covered in the [README](../README.md), building in
[BUILD.md](BUILD.md).

- [In the menu bar](#in-the-menu-bar)
- [Running](#running)
- [Sessions](#sessions)
- [Usage](#usage)
- [Context](#context)
- [Backups](#backups)
- [Clean Up](#clean-up)
- [Settings](#settings)
- [Keyboard shortcuts](#keyboard-shortcuts)
- [Where things are kept](#where-things-are-kept)

The sidebar picks what the window lists. Search narrows the list to rows that
contain every word you type. Click a column's header to sort by it. A
right-click on a row has its commands.

## In the menu bar

While Shepherd runs, the menu bar shows what your sessions are up to:

| Sign | Means |
|---|---|
| ⚠️ | a running session is waiting for you: a question, a plan or a permission |
| 🟢 | at least one is working, and none is waiting |
| 🔴 | none is working, or none is running |

Beside it is how many tokens Claude Code has used today, such as `950`, `1k`,
`1.5k` or `1.2M`. Hover for the exact number. The sign is at most a few seconds
behind, the number five.

It counts every session on this Mac since midnight, running or not, with
their subagents: input, output and what was written to the cache. Reading
from the cache is not counted. Moving a session to the Trash does not lower
the count. The days before are under [Usage](#usage).

To have Shepherd's icon in place of the number, see [Settings](#settings).

- **Click** it to show the window, or to hide it.
- **Right-click** it for a menu with Show Shepherd, Settings, About and Quit.
- **Minimize** and **Close** hide the window into the menu bar. With no window
  open, Shepherd leaves the Dock and ⌘Tab. Changes not saved are kept.
- **Quit** (⌘Q) quits Shepherd and takes it out of the menu bar.

## Running

The Claude Code instances open on this Mac, read again every second while the
window can be seen, and every three while it is hidden.

| Column | Shows |
|---|---|
| State | **Busy**; **Needs you**, when it has a question or wants permission; or **Idle** |
| Session | the session's name. Hover for its ID, process and start time |
| Doing | the tool in use and on what, or how long it has been idle |
| Context | the tokens the session holds now: what the model read and wrote in its last answer |
| Used | the tokens used since the session began: input, output and what was written to the cache. Reading from the cache is not counted, nor are subagents |
| Model | the model that answered last |
| Folder | where it was started |

- **Double-click** an instance to bring its Terminal tab to the front. One in
  another terminal app, in an editor or in the background cannot be shown.
- **Quit Instance** asks first, and warns you if the instance is busy. The
  session is kept and can be resumed.
- **New Session** (⌘N) asks for a folder and starts Claude Code there.

## Sessions

Every session kept on this Mac, with its title, folder, last use, times, size
and ID. A dot before the title means it is open now.

- **Double-click** a session to resume it in a new Terminal window, in the
  folder it was started in. One that is already open is shown instead.
- If the **folder is gone**, Shepherd asks where the project is now. It copies
  the session to that folder's sessions and leaves the original in place.
- **Copy Session ID** (⇧⌘C) copies it, for `claude --resume`.
- **Move to Trash** (⌘⌫) removes a session that is not open. Put it back from
  the Trash if you change your mind.

Two columns say how long a session took, its subagents included:

- **Time Active** is the time it was being worked on. A stretch of more than five
  minutes in which nothing was written to the session is a break and does not
  count, so it is an estimate: a single command that runs for longer than that
  is left out too.
- **Time Total** is all the time from the first prompt to the last answer,
  breaks included. Hover over it for the two moments.

The status bar adds up the active time of the sessions shown, so search for a
project to see how long you spent on it.

A title is the name you gave the session; failing that, the one Claude Code
gave it, or your last prompt.

Claude Code itself deletes sessions it has not used for a while; its
`cleanupPeriodDays` setting says how long it keeps them.

## Usage

A graph of the tokens used on each of the past days, today included, and under
it a list of every day Shepherd knows of on which any were used. The menu over
the graph chooses **Last 7 Days**, the default, or **Last 28 Days**; Shepherd
remembers which, and the status bar has their sum. Hover over a bar for the
exact number: where there is no room for all of them, only the highest bar has
its number and one day a week its name. The tokens are those the menu bar counts, and
are brought up to date as often.

The list also has each day's **Time Active** and its **Time Total**, which
mean what they do for a [session](#sessions), but over all the day's sessions
together: two that work at once count once. The status bar has the active time
of the days in the graph. A dash means the time is not known: the day's
sessions were deleted before Shepherd kept times.

Claude Code deletes old sessions, so Shepherd keeps each day's totals in a file
of its own. The first time it runs, it fills that from the sessions still on
this Mac. After that:

- A day stays in the list when its sessions are deleted.
- If Shepherd was not running for some days, it counts them when it next
  starts, as long as their sessions are still there.
- A day starts at midnight, in the time zone your Mac was in when it was
  counted.

To start over, quit Shepherd and delete the file; see
[Where things are kept](#where-things-are-kept).

## Context

The files that tell Claude Code what to know and how to work:

| Row | Files |
|---|---|
| Instructions | `CLAUDE.md`, `CLAUDE.local.md`, `AGENTS.md`, rules and output styles |
| Memory | what Claude noted for itself about a project |
| Skills | each skill's `SKILL.md` |
| Agents & Commands | agents and slash commands |
| Plans | plans Claude wrote |
| Settings | `settings.json`, `settings.local.json`, `keybindings.json`, `.mcp.json` |

Shepherd looks in `~/.claude`, in the folder of every session and of every
project `~/.claude.json` names, and wherever
Spotlight knows of an instructions file in your home folder.
`~/.claude.json` is not listed: Claude Code rewrites it all the time.

Select a file to read or change it below the list. **Save** is ⌘S. A file with
unsaved changes says "edited", and you can look at others meanwhile. Shepherd
asks before it replaces a file that changed on disk since you opened it, and
before it saves a `.json` file with a mistake in it. A running instance may
not notice a change until its next session.

## Backups

**Back Up Now** (⌘B) writes `claude-backup-<date>-<time>.tgz`, which holds
`~/.claude.json` and `~/.claude` without the caches and other things Claude
Code makes again.

> A backup holds your sessions and sign-ins and is not encrypted. Only your
> account can read the file, but be careful where you copy it.

You can back up while Claude Code is running. If a session was being written
at that moment, Shepherd says so; the backup is still good.

**Restore Backup** checks the whole archive first, and refuses one that is
damaged or that holds anything but Claude Code's configuration. Then:

- a **merge**, the default, puts back what the backup has and keeps
  everything else;
- a **clean restore** also removes everything added since. If it fails, what
  was there is put back.

Leave **Wait for Claude Code to quit first** on: an instance that is running
can write its old configuration back as it quits. Shepherd does not quit
instances for you.

**Restore from File** restores an archive from anywhere. Archives made by the
`claude_code_bkup` script work here, and Shepherd's work with the script.

## Clean Up

Lists what no backup includes, with its size, and deletes it if you agree:
caches, logs, temporary state, old copies of settings and `.DS_Store` files.
Claude Code makes again what it needs. These are deleted at once, not moved to
the Trash.

It includes `~/.claude/file-history`, which Claude Code uses to rewind files
to an earlier point in a session. After a clean-up you cannot rewind to points
before it.

## Settings

**General ▸ Show in the menu bar** chooses between the tokens used today, the
default, and Shepherd's icon.

**Backups ▸ Keep backups in** chooses the folder. Archives already made stay
where they are, and the list shows the chosen folder's.

## Keyboard shortcuts

| Keys | Command |
|---|---|
| ⌘N | New Session |
| ⌘O, or Return in the list | Resume in Terminal, or show it if it is open |
| ⇧⌘C | Copy Session ID |
| ⇧⌘R | Show in Files |
| ⌘⌫ | Move to Trash |
| ⌘S | Save |
| ⌘B | Back Up Now |
| ⌘R | Refresh |
| ⌘F | Search |
| ⌃⌘S | Hide or show the sidebar |
| ⌘M, ⌘W | Hide the window into the menu bar |
| ⌘, | Settings |
| ⌘Q | Quit |

## Where things are kept

| What | Where |
|---|---|
| Backups | `~/Library/Application Support/Hermit OS/shepherd/backups`, unless you chose another folder |
| Tokens used and time worked each day | `~/Library/Application Support/Hermit OS/shepherd/usage.json` |
| Preferences | `defaults read io.camb.hermit.shepherd` |
| Running instances (Claude Code's) | `~/.claude/sessions` |
| Sessions (Claude Code's) | `~/.claude/projects` |

Claude Code does not document the format of its files, so a future version may
change it. Shepherd then shows less, such as a session without a title.
