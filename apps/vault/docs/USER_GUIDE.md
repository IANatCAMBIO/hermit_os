# Vault — User Guide

The full reference for Vault. See [README.md](../README.md) to install it and
[BUILD.md](BUILD.md) to build it.

- [Databases](#databases)
- [Unlocking and locking](#unlocking-and-locking)
- [Groups and entries](#groups-and-entries)
- [Copying and opening](#copying-and-opening)
- [Search](#search)
- [The inspector](#the-inspector)
- [Passwords](#passwords)
- [One-time codes](#one-time-codes)
- [Auto-Type](#auto-type)
- [Filling Browser](#filling-browser)
- [The menu bar](#the-menu-bar)
- [Settings](#settings)
- [Database settings](#database-settings)
- [Where things are kept](#where-things-are-kept)
- [Keyboard shortcuts](#keyboard-shortcuts)
- [Differences from MacPass](#differences-from-macpass)

## Databases

A database is one KeePass file. Vault reads and writes KeePass 2
(`.kdbx`, versions 3.1, 4 and 4.1) and KeePass 1 (`.kdb`). A `.kdbx` file
is written in the oldest version its contents allow, but never in an older
version than the file already has, as KeePassXC does: a KDBX 4.1 file
stays 4.1 even if nothing in it needs more than 3.1. Argon2 key
derivation, data from plugins and KeePassXC, and public custom data need
KDBX 4; group tags, custom icon names, "exclude from reports" and an
entry's or group's previous group (recorded when you move it) need 4.1.
Moving an entry or group, or deleting one to the Recycle Bin, therefore
makes a KDBX 3.1 or 4.0 file 4.1. A
`.kdb` database is
saved as `.kdb`; to convert it, use **Save As** and pick the format in the
panel's **Format** menu, which warns when the chosen format cannot hold
everything in the database. The format is the one KeePassXC, KeePass,
Strongbox and KeePassium use, so the same file opens on other platforms.

- **File ▸ New Database** (⌥⌘N) makes a new database from KeePass's
  starter groups; you set its master password, a key file, or both, when
  you first save it. It is KDBX 4, encrypted with AES-256, its key derived
  with Argon2id (64 MiB of memory, 30 passes, 4 threads; about half a
  second to unlock on an Apple M1). The save panel starts in the folder of
  the database the Hermit OS apps share, `~/Library/Application Support/Hermit
  OS` unless you moved it; you can save anywhere.
- **Having it monitored.** When you save a database to a new file (a new
  database, **Save As**, or upgrading a `.kdb` file), Vault asks whether
  [Hermit OS Database Manager](../../hermit_db/README.md) should monitor it:
  check it for damage and back it up. **Monitor** hands it the file, starting
  the app if need be. It monitors one Vault database at a time, so if it has
  another, the question names the one it would drop, and Return means
  **Don't Monitor**. Vault does not ask when the Database Manager is not
  installed or has that file already. You can change your mind in the
  Database Manager, under Settings ▸ Vault.
- **Upgrading an older database.** When you unlock a database in an older
  format, Vault offers once per opening to upgrade it: a KeePass 1
  (`.kdb`) file, a KDBX 3.1 file, a KDBX 4 file still on AES key
  derivation, or Argon2 below 64 MiB or below 64 MiB × 30 passes of work
  (MacPass's old Argon2 default was 1 MiB and 2 passes). The offer says
  what the database uses now and what it will use. **Upgrade and Save**
  sets Argon2 (Argon2id, or Argon2d at the same cost for a database
  already on Argon2d) and saves the file as KDBX 4; the encryption is kept,
  since AES-256, ChaCha20 and Twofish are all current. For a `.kdb` file
  the button is **Upgrade and Save As…**: you name a new `.kdbx` file,
  Vault works on that from then on, and the `.kdb` file is left as it was.
  **Not Now** changes nothing. Tick **Don't ask again for this database**
  to stop the offer for that file (stored, hashed, under
  `DatabasesNotToUpgrade` in Vault's preferences; `defaults delete
  io.camb.hermit.vault DatabasesNotToUpgrade` brings it back). No offer
  comes for a read-only file, or while a master password change reminder
  is showing. An upgraded database opens in KeePassXC 2.3 or later and
  KeePass 2.35 or later, and not in older apps.
- **File ▸ Open** (⌘O) opens a database. The panel shows `.kdbx` and `.kdb`
  files, whichever app macOS has given those extensions to; tick **Allow
  all files** to pick a database with another name, and **Show hidden
  files** for dot-files.
- **File ▸ Save** (⌘S), **Save As** (⇧⌘S) and **Save a Copy** (⌥⌘S; hold
  ⌥ in the File menu to see it). Saving writes the whole file anew. With
  **Enable Autosave** on (Settings ▸ General; on by default), macOS
  saves the database for you as you work.
- **File ▸ Merge With…** merges another database file into this one,
  keeping the newer version of each entry and the older one in its
  history; use it when two synced copies have diverged. If the other file
  has a different password, Vault asks for it.
- **File ▸ Import From ▸ XML…** opens a KeePass XML file as a new, unsaved
  database; the open one is not changed. You set a password when you save. **File ▸
  Export To ▸ XML…** writes KeePass's unencrypted XML, readable by your
  account only. An exported file
  holds every password in plain text: delete it once you are done with it.
- **If the file changes on disk** while it is open (a sync service
  replaced it), Vault asks whether to merge the changes, keep the other
  version and discard yours, or keep yours and ignore the other; a
  checkbox makes the answer the default. Settings ▸ General ▸ If file
  changes sets the default. A locked database just reloads.

**File icons and the default app.** A database's icon in Finder, and in
the title bar of its window, comes from the app macOS opens it with. With
Vault that is its chest for `.kdbx` and `.kdb` databases, and a key for
`.keyx` key files. When another KeePass app such as MacPass or
KeePassXC is installed, macOS may give `.kdbx` files that app's type and
icon. To make Vault the app for all three, with its icons, click **Make Vault
the Default App** in Settings ▸ General ▸ KeePass Files: it sets Vault
for every type macOS knows `.kdbx`, `.kdb` and `.keyx` by (Vault's, MacPass's, and
the one a file gets when an app such as KeePassXC claimed only the
extension). The box says which apps open them now; the button is greyed
out once Vault opens them all. Finder may take a moment, or a relaunch, to
redraw icons it has already shown. To undo it, choose another app in a
file's Get Info ▸ Open with and click Change All….

## Unlocking and locking

A database opens locked. Enter its master password, choose its key file
(drag one onto the path control, or click it), or both, and click
**Unlock** (Return). A wrong password shakes the window. Opening a `.keyx`
file from Finder chooses it for the frontmost locked database; with none
on screen, Vault says to open the database first.

**File ▸ Lock** (⌘L) locks the front database, saving unsaved changes
first: the window keeps its place and asks for the password again. A
database with no password yet asks you to set one before it locks. Vault
also locks every open database by itself after the idle time set in
Settings ▸ Security (time without keyboard or mouse use in Vault itself,
whatever you do in other apps), and, as chosen there, when the Mac sleeps (on by
default), the screen sleeps or you log out.

**Saves are checked.** After each save Vault reads the file back from
disk and opens it again, in the background; if it does not open, Vault says
so while the database is still in memory, so it can be saved elsewhere.
The key is held for that check, about as long as an unlock takes, even if
you lock meanwhile, and quitting waits up to four seconds for it. What
Vault finds, then and at each unlock, goes with the file's SHA-256 into
the database the Hermit OS apps share, where [Hermit OS
Database Manager](../../hermit_db/README.md) learns whether the file and its
backups are sound. No password, key or content is recorded. Only KDBX 4
files are recorded; upgrade an older one to have it covered.

**Remember key files.** Settings ▸ Security ▸ Remember Keyfile for
Databases fills in a database's key file the next time it is opened. The
preference stores which key file path goes with which database (never the
key itself), and only for databases that have both a password and a key
file; **Clear all stored locations** forgets them.

## Groups and entries

The window has three panes: groups on the left, the entries of the
selected group in the middle, and the inspector on the right (⌘I shows or
hides it; ⌥⌘G, ⌥⌘E and ⌥⌘I move the keyboard focus between the panes).
Clicking a row selects it as soon as the button goes down.

- **New Entry** (⌘N) and **New Group** (⇧⌘N), from the toolbar's buttons,
  the File and Item menus or a right-click. The arrow beside the toolbar's
  New Entry button lists the database's entry templates.
- **Duplicate Entry** (⇧⌘D) copies the entry at once. **Duplicate Entry
  with Options…** asks whether to reference the original's user name and
  password instead of copying them, and whether to copy its history.
- Drag entries and groups between groups to move them; hold ⌥ to copy.
  Dragging to another database's window copies.
- **Delete** (⌘⌫) moves an entry or group to the Trash group (the
  database's Recycle Bin), from which it can be dragged back; with the
  Recycle Bin off, or for an item already in it, it deletes for good.
  **Empty Trash** (⇧⌘⌫) deletes the Trash's contents for good.
- **Show History** (⌃⌘H) lists earlier versions of the entry; select one to
  view it, and **Restore Entry** in the context bar brings it back.
  **Exit History** returns to the list.
- The entry list's columns (right-click the header) are title, user name,
  password, URL, notes, attachments, modified, created, history count and
  TOTP; the same menu shows passwords in clear text. Click a header to
  sort. Expired entries and groups show a red warning icon in place of
  their own.

## Copying and opening

| Action | Shortcut | Notes |
|---|---|---|
| Copy User Name | ⇧⌘C | |
| Copy Password | ⌥⌘C | |
| Copy URL | ⌘U | Item ▸ URL |
| Open URL | ⇧⌘U | Item ▸ URL; in the browser set in Settings ▸ Workflow |

Double-clicking an entry's user name, password or TOTP copies it;
double-clicking its URL copies or opens it, and double-clicking its title
opens the inspector or does nothing (Settings ▸ Workflow). Copied
values are cleared from the clipboard after the delay set in Settings ▸
Security, when a database is locked (unless the delay is Never), and when
Vault quits if you choose; something you copied since is left alone; **Prevent Universal
Clipboard support** keeps them off your other devices. An overlay
confirms each copy.

## Search

⌘F (Edit ▸ Find…) moves to the search field at the right of the toolbar.
Typing searches the whole database, except groups set not to be searched;
the context bar under the toolbar picks the fields searched (Title,
Username, Password, URL, Notes, or Everywhere), and its menu offers two
special filters: Duplicate Passwords and Expired. The search field's menu
keeps recent searches until the database is locked; they are never stored
on disk. Escape, or the field's ✕, ends
the search. Settings ▸ Workflow can put the focus in the search field
whenever a database is unlocked.

## The inspector

The inspector edits the selected entry or group.

- **General**: title, user name, password (its **Generate** button opens
  the password generator), URL, expiry date, tags, custom fields (+ adds
  one; protected fields are masked), the current one-time code if the
  entry has one, and the entry's UUID.
- **Files**: attachments. Drag files in or click +; right-click one to
  preview, save or delete it. **File ▸ Quicklook** (⌘Y) previews the
  selected attachment once Settings ▸ Integration ▸ Enable Quicklook
  Preview is on; it copies the file to a temporary location for the
  preview.
- **Autotype**: whether the entry takes part, Obfuscate Autotype, its own
  sequence, and window associations (below).
- **Notes**, under the tabs, for the entry or group.
- For a **group**: its name, icon, expiry, tags, its own Auto-Type
  sequence, and whether its entries are searched or auto-typed (yes, no,
  or inherit from the parent group).

Click the icon to choose another: the built-in KeePass icons, icons
already in the database, an image file dragged onto the grid, or, for an
entry, **Download Icon**, which fetches the favicon of the entry's URL
host directly or through DuckDuckGo or Google, as set in Settings ▸
General. **Use Default Icon** resets it; hold ⌥ to delete icons added to
the database.

## Passwords

**Window ▸ Password Generator** (⌥⌘P), or the **Generate** button beside
an entry's password, makes a random password: a length, which character
sets (A-Z, a-z, 0-9, #!? and Custom), **Use characters from every group**,
and the entropy in bits. **Use Password** puts it in the entry; **Copy
password to pasteboard** also copies it; **Set Default** keeps the
settings, for all entries or only the selected one. Settings ▸ Workflow
generates a password for every new entry, and for entries made from
templates (both on by default).

**File ▸ Change Master Password…** changes the database's password and key
file. **Generate Keyfile** makes a new one (`.key`, or `.keyx` for KDBX 4
databases); keep it somewhere other than next to the database.

## One-time codes

An entry can hold a TOTP secret. To set one up, click the arrow beside the
+ under the inspector's custom fields and choose **Edit
Time-One-Time-Password settings.** Then paste the Base32 secret or an
`otpauth://` URL, or drop a QR code image onto the QR Code well; the
sheet also shows the QR code for the settings, for another device to
scan. Type is RFC 6238, Steam, or Custom settings (hash algorithm SHA-1,
SHA-256 or SHA-512, time step, and 6 to 8 digits). **Save Settings**
stores it as an `otpauth://` URL in the entry's `otp` field, the layout
KeePassXC uses. The inspector then shows the current code with the
seconds remaining; its Copy button copies it, and the button beside it
reopens the settings.

## Auto-Type

Auto-Type types an entry's user name and password into another app, as if
from the keyboard.

1. Turn it on in **Settings ▸ Integration ▸ Enable global Autotype**
   and set its shortcut (⌃⌥M by default).
2. Give Vault **Accessibility** and **Screen Recording** permission when
   macOS asks (System Settings ▸ Privacy & Security).
3. In any app's sign-in form, press the shortcut. Vault finds the entries
   that match the frontmost window; if exactly one matches, it types that
   entry's sequence, and if several match (or **Always show confirmation
   before executing Autotype** is on), it asks which.

**Item ▸ Perform Autotype** (⌘T) types the selected entry into the app
you used last, using a matching window association's sequence if there
is one and the entry's own otherwise.

**Matching.** An entry matches a window when one of its window
associations (Inspector ▸ Autotype) matches the window title, `*` being
any text. Otherwise Settings ▸ Integration decides: the entry's title
(on by default), URL, URL host or tags appearing in the window title.
Reading other apps' window titles needs **Screen Recording** permission;
without it, the shortcut finds no matches.

**Sequences.** The default is `{USERNAME}{TAB}{PASSWORD}{ENTER}`; an entry,
a group, or a window association can have its own. Placeholders include
`{USERNAME}`, `{PASSWORD}`, `{URL}`, `{TITLE}`, `{NOTES}`, `{S:field}` for
a custom field, `{TOTP}`, key names (`{TAB}`, `{ENTER}`, `{UP}`, `{F1}`,
…), `{DELAY 200}` (one 200 ms pause), `{DELAY=200}` (a 200 ms pause before
every following key), and `{CLEARFIELD}` (empties the field first). `^`,
`+` and `%` hold Control, Shift and Option for the next key; with
**Interpret ⌃ as ⌘** on (the default), Control is sent as ⌘. The
**Autotype builder** (the button beside a sequence field) builds one from
its tokens; **Set Autotype Sequence** writes it to the field.

**Pick characters.** `{PICKCHARS}` asks which characters of the password
to type, for sites that ask for "the 3rd and 7th character";
`{PICKFIELD}` asks which field to type.

**Autotype Doctor** (Window menu) shows whether Accessibility and Screen
Recording are granted and opens the right System Settings pane. **File ▸
Fix Autotype…** (hold ⌥ while opening the File menu) repairs sequences
damaged by MacPass 0.4.

## Filling Browser

Hermit OS [Browser](../../browser/README.md) fills sign-in forms and
one-time codes from Vault: Vault serves them itself, with nothing to
install. With Vault running and the database unlocked, a click on the
chest beside a sign-in field offers the entries whose URL matches the
site. Browser's guide has the details.

Vault answers only Browser, recognised by its bundle identifier and its
signing certificate, which must be the one Vault is signed with: install
both apps with the same `CODESIGN_IDENTITY` ([BUILD.md](BUILD.md)). A
Browser from before both had the hardened runtime has to be installed again.
Signed ad hoc, Vault answers no one. It hands out an entry only for the
site asked about, only while the database is unlocked, never changes the
database and never logs a value.

## The menu bar

Vault keeps a treasure chest in the menu bar (Settings ▸ General ▸
Keep Vault in the menu bar; on by default):

- **Minimize** (the yellow button, or Window ▸ Minimize, ⌘M) hides the
  window into the menu bar instead of the Dock. A window with a question
  open on it (a sheet) stays until you answer it.
- While none of Vault's windows is open, whether hidden or closed, Vault
  leaves the Dock and ⌘Tab and lives in the menu bar only. It comes back
  to the Dock as soon as a window opens. Closing the last window never
  quits Vault in this mode.
- **Click the chest** to bring Vault back, in front of every other app:
  the windows you hid, the last one hidden in front, or with none the last database (when Reopen last
  Database after Launch is on) or the welcome window. Click it while
  Vault's windows are on screen, even behind another app's, and they go
  back into the menu bar.
- **Right-click or Control-click** it for its menu: Show Vault, Lock All
  Databases, Password Generator, Settings…, About Vault and Quit
  Vault.

Hiding a window does not lock its database; Lock All Databases, ⌘L or the
Security settings do. Closing a window (the red button, ⌘W) closes its
database, which opens locked the next time. To keep it unlocked instead,
turn on Settings ▸ Security ▸ **Keep databases unlocked in the menu bar
when their window is closed**: closing then hides the window as Minimize
does, and clicking the chest brings it back. To close such a database for
good, lock it (⌘L) and close its window; a locked database, or a new one
not saved to a file yet, always closes. Quitting with unsaved changes (Autosave off)
brings hidden windows back first so Vault can ask about them.

Turn the setting off and Vault is an ordinary Dock app: the chest goes,
hidden windows come back, and Minimize puts windows in the Dock. Double-
clicking a title bar, when System Settings ▸ Desktop & Dock makes that
minimize, still minimizes to the Dock either way.

## Settings

Vault ▸ Settings…, ⌘,. The window is the Settings window every Hermit OS
app shares: a row of tabs at the top (General, Security, Integration,
Workflow), each an icon over its name. Click one to show its
settings; the window takes the tab's height and names it in its title.

**General**
- Keep Vault in the menu bar (on): see [The menu bar](#the-menu-bar).
- KeePass Files: which apps open `.kdbx`, `.kdb` and `.keyx` files, and
  **Make Vault the Default App**; see [Databases](#databases).
- Reopen last Database after Launch.
- Enable Autosave (takes effect once documents are closed and reopened).
- If file changes: Ask; Load Changed Version and Discard Mine; Keep My
  Version and Ignore Other Changes; or Merge Changes.
- Favicon download: Direct download from the site, or through DuckDuckGo
  or Google, which see only the host name.

**Security**
- Clear Copied Items: never, or after 10 seconds, 30 seconds (the
  default), 1 minute or 5 minutes; Clear Clipboard on Quit (on).
- Prevent Universal Clipboard support (on).
- Lock while idle: never (the default), or after 1, 5 or 15 minutes; lock
  after sleep (on), log out or screen sleep.
- Keep databases unlocked in the menu bar when their window is closed
  (off; needs Keep Vault in the menu bar): see
  [The menu bar](#the-menu-bar). The lock settings above still apply.
- Remember Keyfile for Databases, and Clear all stored locations.
- Allow Window Screenshots (off by default: database windows are hidden
  from screenshots and screen recordings).

**Integration**
- Autotype: Enable global Autotype, its shortcut, Always show
  confirmation before executing Autotype, matching on entry title, URL,
  URL host or tags, Interpret ⌃ as ⌘, and Run Autotype Doctor… when a
  permission is missing.
- Enable Quicklook Preview of attachments.

**Workflow**
- Open URLs in: the default browser or a chosen one.
- Double-click on URL: Copies URL or Opens URL. Double-click on Title:
  Opens Inspector or Is Ignored.
- Generate password for new entries, and for entries created from
  templates.
- Hide application after copying to clipboard.
- Focus search after unlocking database.

## Database settings

**File ▸ Database Settings…** (per database):

- **General**: database name, description, compression (None or GZip), a
  colour stored in the file, and the file format (shown, not set).
- **Security**: the encryption (AES, ChaCha20 or Twofish) and key
  derivation (AES, Argon2d or Argon2id) with its parameters: rounds for
  AES; threads, iterations and memory for Argon2. Choosing Argon2 fills in
  the defaults new databases use: 64 MiB, 30 iterations, 4 threads.
  **Generate Parameters** measures this Mac and fills in the cost that
  takes about one second to unlock: the rounds for AES; for Argon2, the
  iterations at the memory and threads shown, as KeePassXC does (on an
  Apple M1, about 70 iterations at 64 MiB and 4 threads). More is slower
  to unlock and slower to attack; a phone or an older computer that opens
  the same file takes longer. The button is greyed out while it measures,
  and nothing changes until you press OK. Choosing AES makes the file KDBX 3.1 only if
  it is not already newer and nothing in it needs KDBX 4.
- **Advanced**: Enable Entry History with its maximum size and number of
  items; Enable Recycle Bin and its group; the default user name for new
  entries; the template group; and the master key's recommended and
  forced change intervals in days, or a forced change once after the next
  unlock.

## Where things are kept

| What | Where |
|---|---|
| Databases | wherever you save them |
| Settings | `~/Library/Preferences/io.camb.hermit.vault.plist` (`defaults read io.camb.hermit.vault`) |
| Browser's socket, while Vault runs | `~/Library/Application Support/Hermit OS/run/vault.sock`, mode 0600 |
| When each database was last found sound or damaged, for Database Manager (its path, time and a checksum; no passwords) | the `vault_proofs` setting in the shared Hermit OS database |
| Quick Look copies | a temporary folder, deleted when the preview closes |

Vault keeps no passwords outside the database: no keychain items, no
cache.

## Keyboard shortcuts

| Shortcut | Action |
|---|---|
| ⌥⌘N | New Database |
| ⌘O | Open |
| ⌘S / ⇧⌘S / ⌥⌘S | Save / Save As / Save a Copy |
| ⌘L | Lock the front database |
| ⌘W | Close (hides an unlocked database instead, with Keep databases unlocked in the menu bar on) |
| ⌘N / ⇧⌘N | New Entry / New Group |
| ⇧⌘D | Duplicate Entry |
| ⌘⌫ | Delete |
| ⇧⌘⌫ | Empty Trash |
| ⇧⌘C / ⌥⌘C | Copy User Name / Copy Password |
| ⌘U / ⇧⌘U | Copy URL / Open URL |
| ⌘T | Perform Autotype with the selected entry |
| ⌃⌘H | Show History |
| ⌘F | Find (search) |
| ⌘I | Show or hide the inspector |
| ⌥⌘G / ⌥⌘E / ⌥⌘I | Focus groups / entries / inspector |
| ⌘Y | Quick Look the selected attachment |
| ⌥⌘P | Password Generator |
| ⌥⌘T | Show or hide the toolbar |
| ⌘M | Minimize into the menu bar (into the Dock with Keep Vault in the menu bar off) |
| ⌘, / ⌘? | Settings / help (Vault's page on GitHub) |
| ⌃⌥M | Global Auto-Type (Settings ▸ Integration) |

## Differences from MacPass

Vault is MacPass 0.8.2 with these changes:

- Built with a plain Makefile, its interface written in code; no Xcode,
  no Sparkle. Updates come from rebuilding, not from an update feed.
- **No Touch ID unlock.** MacPass's Touch ID unlock needs a keychain
  entitlement that requires an Apple provisioning profile; Vault unlocks
  with the master password and key file only.
- Hermit OS window chrome: a title bar over an icon-only toolbar that
  cannot be customised, a fixed-width search field at its end, and rows
  that select on mouse-down. Liquid Glass is off.
- Its own identity (`io.camb.hermit.vault`): preferences and
  document types are separate from MacPass's, so both can be installed.
- **Lives in the menu bar** (optional, on by default): Minimize hides a
  window into it and Vault leaves the Dock while no window is open.
  Closing a window can keep its database unlocked there (off by default).
- A treasure chest for its icon and its databases' icons, in place of
  MacPass's padlock, and a key for `.keyx` key files, which it also opens.
- Fills Browser's sign-in forms itself (`src/browser_fill.m`), with no
  plugin.
- No plugins: MacPass's are loaded into the process that holds the open
  databases, so Vault has none. What they stored in entries stays there,
  and Show Plugin Data shows it. Vault never contacts macpass.app.
- Fixes: the private-window setting for opening URLs now works (it has no
  control in Settings; `defaults write io.camb.hermit.vault
  UsePrivateBrowsingWhenOpeningURLs -bool YES` turns it on, and only
  Chrome, chosen in Open URLs in, has a private mode Vault knows); Argon2id's
  thread and iteration limits were swapped; settings steppers could
  overflow; the Change Password sheet hides empty error rows; Auto-Type
  no longer crashes when a window cannot be captured; and the Autotype
  builder's Set button now sets the sequence.
- The Reference Builder, which MacPass never showed, is gone.
- **Current KeePass format by default**, following KeePassXC: new
  databases are KDBX 4 with Argon2id at 64 MiB and 30 passes (MacPass made
  KDBX 3.1 with AES key derivation, and its Argon2 default was 1 MiB and 2
  passes); older databases are offered an upgrade when unlocked; saving
  never writes an older KDBX version than the file had; and an entry's
  previous group (KDBX 4.1) is saved instead of dropped, and only in 4.1
  files.
