# Drives user guide

Installing is covered in the [README](../README.md), building in
[BUILD.md](BUILD.md).

- [The Google client](#the-google-client)
- [The drives](#the-drives)
- [Working in a mounted drive](#working-in-a-mounted-drive)
- [Links](#links)
- [When something is wrong](#when-something-is-wrong)
- [Activity](#activity)
- [In the menu bar](#in-the-menu-bar)
- [Settings](#settings)
- [Keyboard shortcuts](#keyboard-shortcuts)
- [Where things are kept](#where-things-are-kept)
- [Moving from MountGoogle](#moving-from-mountgoogle)

## The Google client

Google only lets an app in that has introduced itself, with what it calls an
OAuth client. Drives comes without one, so you make your own, once:

1. In the [Google Cloud Console](https://console.cloud.google.com), create a
   project.
2. Under **APIs & Services ▸ Library**, enable the **Google Drive API**.
3. Set up the **OAuth consent screen**. In an organisation's account, choose
   *Internal*. In a personal one, choose *External* and then publish the
   app: while it is in *Testing*, Google ends each sign-in after seven days.
4. Under **Credentials**, create an **OAuth client ID** of the type
   **Desktop app**, and download its JSON file.
5. In Drives, open **Settings ▸ Google**, click **Read from File…** and choose
   that file. You can also paste the ID and the secret.

You can delete the file afterwards. An External client that Google has not
verified shows a warning when you sign in; it is your own app, so you can
continue.

**Drives ▸ Sign In to Google…** opens Google's page in your browser and waits
for you to agree. Drives asks for access to all your files, since it shows
them all. **Sign Out…** forgets the sign-in. Drives that are mounted stay, but
what is not on this Mac yet cannot be opened until you sign in again.

## The drives

The window lists My Drive and every shared drive you can open.

| Column | Shows |
|---|---|
| Status | how the mount is (below), or that the drive is not mounted |
| Drive | its name |
| Access | whether it is mounted to read and write, or read only |
| Folder | where it is mounted |
| Link | its [link](#links), if you made one |

| Status | Means |
|---|---|
| Mounted | it is mounted, and answers |
| Checking | it has not been checked yet, or has only just stopped answering |
| Errors | it answers, but macOS has logged errors for it in the last few minutes |
| Not answering | it has not answered for a minute and a half: remount it |
| Not allowed | it is switched off in System Settings |

- **Mount** makes a folder of the drive in `~/Library/CloudStorage`. macOS
  keeps it there across restarts, whether or not Drives runs.
- **Mount Read Only** makes one in which nothing can be changed. To change
  how a drive is mounted, unmount it and mount it again.
- **Unmount** removes the folder from the Mac. The files stay in Google
  Drive. If a change had not been sent yet, macOS keeps it, and Drives tells
  you in which folder.
- **Remount** unmounts and mounts again, and keeps the link.
- **Show in Files** (⇧⌘R) opens the folder in Files, or in Finder if Files is
  not installed.
- **Double-click** a drive to open its folder, or to mount it.

Search narrows the list to rows that contain every word you type. Click a
column's header to sort by it.

## Working in a mounted drive

- **Files are fetched when you open them** and kept until macOS needs the
  room.
- **Google documents** (Docs, Sheets, Slides, Drawings, Forms) have nothing to
  download. Each is a small `.webloc` file that opens it in your browser. Part
  of its ID is in the name, since Google Drive allows two documents of the
  same name in a folder. They can be renamed, moved and deleted, not written.
- **What you change is uploaded** when the program you used saves it.
- **Deleting moves to Google Drive's trash**, where you can restore it. It
  does not go to the Mac's Trash.
- **Changes made elsewhere** show up within about a minute while Drives runs.
- **A `/` in a name** appears as `:` on the Mac, and the other way around.
- **Packages** (`.band`, `.app`, `.rtfd` and the like), which a Mac shows as
  one file, are folders in Google Drive. Drives sends all that is in one, and
  only what changed when you save it again. A package is shown on your other
  Macs once all of it is there. What you change in it on Google's website is
  not noticed until the package is next saved from a Mac. Extended attributes
  are not kept.
- **`.DS_Store` and `._` files**, and symbolic links outside a package, stay on
  the Mac and are not uploaded.

If the connection fails, macOS holds a change back and Drives has it tried
again as soon as Google answers. A file that had arrived already is not
uploaded twice.

If a file was changed both here and elsewhere, the last one saved wins;
Google Drive keeps the earlier versions for a while under **Manage versions**.

## Links

**Make Link…** (⌘L) puts a symbolic link to a mounted drive wherever you
choose, such as `~/Work`. A drive has one: making another removes the first.
Drives never replaces a file or folder that is in the way. **Remove Link** takes it
away, and so does unmounting the drive.

## When something is wrong

While Drives runs, it checks every few minutes that each mount answers, and
notifies you if one stops. **Remount** in the notification, or in the window,
usually clears it. A new mount, or a Mac that has just woken, can take a
minute to answer.

If a mount stays at *Not allowed*, look in **System Settings ▸ General ▸ Login
Items & Extensions ▸ File Providers**.

If Drives asks you to sign in again every week, your client is still in
*Testing*: see [The Google client](#the-google-client).

## Activity

**Window ▸ Activity** (⌥⌘A) shows what the mounts use of the Mac: the
processor (100% is one core) and memory of Drives' extension and of macOS's own
File Provider, which also serves iCloud Drive and other apps' drives. It
measures every three seconds while the window is open and shows up to half an
hour. Point at a graph for the values at that moment.

Below is what macOS's File Provider and Drives' extension logged in the last
half hour (listings, uploads, downloads and what failed), with errors in bold.
Names of files are not shown in it. **Errors only** leaves out the rest, and **Read Again** brings it up to
date.

## In the menu bar

Drives stays in the menu bar while it runs. A ⚠️ appears
beside its icon when a mount is stuck or not allowed.

- **Click** it to show the window, or to hide it.
- **Right-click** it for a menu with Show Drives, Activity, Settings, About
  and Quit.
- **Minimize** and **Close** hide the window into the menu bar.
- **Quit** (⌘Q) quits Drives. The drives stay mounted.

## Settings

| Section | Setting | Default |
|---|---|---|
| General | **Start Drives at login**, in the menu bar without its window | off |
| General | **Tell me when a mount stops answering** | on |
| Google | the **client ID** and **secret**, which you can read from Google's file | none |

Another client ID signs you out, because a sign-in belongs to the client it
was made with.

## Keyboard shortcuts

| Shortcut | Does |
|---|---|
| ⇧⌘M | Mount |
| ⌥⇧⌘M | Mount Read Only |
| ⌘E | Unmount |
| ⌥⌘R | Remount |
| ⇧⌘R | Show in Files |
| ⌘L | Make Link… |
| ⌘R | Refresh |
| ⌘F | Search |
| ⌥⌘A | Activity |
| ⌘, | Settings |
| ⌘W | Close the window; Drives stays in the menu bar |
| ⌘Q | Quit |

## Where things are kept

| What | Where |
|---|---|
| the mounted drives | `~/Library/CloudStorage/Drives-…` |
| the Google client and your sign-in | your login keychain, as `io.camb.hermit.drives.google` |
| the list of links | `~/Library/Application Support/Hermit OS/drives/links.json` |
| the settings | the user defaults of `io.camb.hermit.drives` |

## Moving from MountGoogle

Drives grew out of MountGoogle. The two are separate apps to macOS, and Drives
takes nothing over from it:

1. In MountGoogle, make sure nothing is still uploading, unmount every drive
   and remove its links.
2. Uninstall MountGoogle, its background agent included.
3. Set up Drives as in the [README](../README.md#first-run). The same Google
   client works.
