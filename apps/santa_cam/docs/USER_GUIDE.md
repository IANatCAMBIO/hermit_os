# Santa Cam — User Guide

The full reference. See [README.md](../README.md) to install it and
[BUILD.md](BUILD.md) to build it.

- [Watching](#watching)
- [What sets it off](#what-sets-it-off)
- [The pictures](#the-pictures)
- [Commands](#commands)
- [When something goes wrong](#when-something-goes-wrong)

## Watching

**Start Watching** goes through three stages, shown over the picture and in the status bar:

1. **Leave the room**: 20 seconds in which nothing is looked at, counted down
   in large type over the picture.
2. **Learning the room**: about 5 seconds. Keep out of view.
3. **Watching for Santa.**

While watching, the Mac does not go to sleep by itself; its display may.
Closing the lid still puts it to sleep, and closing the window quits the app.

The app uses the Mac's default camera.

## What sets it off

Five times a second the picture is averaged down to a 96 × 54 grid and
compared with the learned room. The largest connected patch that differs is
the moving object. A picture is taken when it is

- at least **2.5 %** of the view, twice in a row ("Large object"), or
- at least **0.4 %** of the view, and macOS sees a person there ("Person").

By estimate, an adult across a living room fills about 5 % and a cat under
1 %. A cat right in front of the camera is large, and will be photographed.

- **Changes of exposure** shift the whole picture alike, and are subtracted.
- **Blinking lights** raise the bar for the part of the view they are in.
- **What stays put** joins the room within a minute or so: a present under
  the tree is photographed as it arrives, not all night.

While something keeps moving, a picture is taken every 4 seconds.

The numbers are constants at the top of `src/watcher.m` and `src/motion.c`.

## The pictures

They are JPEGs in `~/Pictures/Santa Cam`, named for the time and what set them
off (`person`, `large_object` or `test`):
`santa_2026-12-24_23-58-07-412_person.jpg`. The app never deletes one. The status
bar shows the latest, and a large banner over the picture the number caught
since the app was opened.

## Commands

| Command | Shortcut |
|---|---|
| Start Watching / Stop Watching | ⌘R |
| Take a Test Photo | ⌘T |
| Show Photos | ⌘O |
| Close (and quit) | ⌘W |

**Show Photos** opens the pictures' folder in the Files app, or in Finder if
Files is not installed.

## When something goes wrong

- **"Santa Cam may not use the camera"**: allow it in System Settings ▸
  Privacy & Security ▸ Camera, then open the app again.
- **"The camera stopped"**: the app tries again every 5 seconds.
- **Nothing was caught**: check with a test photo, taken in the light there
  will be at night, that the room can be seen.
