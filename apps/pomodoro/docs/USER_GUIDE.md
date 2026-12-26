# Pomodoro — User Guide

The full reference. See [README.md](../README.md) to install it and
[BUILD.md](BUILD.md) to build it.

- [The timer](#the-timer)
- [Do Not Disturb](#do-not-disturb)
- [Sounds](#sounds)
- [Commands](#commands)
- [Settings and where they are kept](#settings-and-where-they-are-kept)
- [When something goes wrong](#when-something-goes-wrong)

## The timer

| Phase | Length | When it ends |
|---|---|---|
| Pomodoro | 25 minutes | it is counted, and the break starts at once |
| Short Break | 5 minutes | the next pomodoro waits for **Start** |

The window's title says which phase it is. **Reset** puts the current phase
back to its full length, paused. The count of completed pomodoros starts at 0
each time the app is opened.

The marks on the tomato are one second apart, and pass the pointer as time runs. In
the last ten seconds of a phase they run out. With **Reduce Motion** on in
System Settings, it moves once a second instead of gliding.

Time goes on while the Mac sleeps, and setting the clock does not change it. A
phase that ran out during sleep ends when the Mac wakes; the time slept beyond
that is dropped, so the break that follows a pomodoro is a full one.

Closing the window quits the app.

## Do Not Disturb

With **Do Not Disturb During Pomodoros** on, the app turns Do Not Disturb on
when a pomodoro starts, and off when it ends, is paused or is reset, and when
the app quits. It turns off only what it turned on: if Do Not Disturb was on
already, it is left alone.

macOS lets no app but Apple's switch Do Not Disturb, so Pomodoro does it the
way you would: it opens Control Center, opens Focus, presses Do Not Disturb and
closes the panel. You see that for about a second, and it needs the
Accessibility permission.

## Sounds

Glass sounds at the end of a pomodoro and Blow at the end of a break, and the
Dock icon bounces once if another app is in front. **Ticking Sound** adds the
ticking of a kitchen timer during pomodoros.

## Commands

| Command | Shortcut | In the toolbar |
|---|---|---|
| Start / Pause | ⌘R, or Return | no: the large button |
| Reset | ⇧⌘R | yes |
| Do Not Disturb During Pomodoros | ⌘D | the moon, filled when on |
| Ticking Sound | ⌘T | the speaker, struck through when off |
| Settings… | ⌘, | no |
| Close (and quit) | ⌘W | no |

## Settings and where they are kept

Settings has the two options, both off at first. They can be changed there, in
the Timer menu or in the toolbar, and take effect at once. They are kept in the
preferences domain `io.camb.hermit.pomodoro`:

| Key | Option |
|---|---|
| `do_not_disturb` | Do Not Disturb During Pomodoros |
| `ticking` | Ticking Sound |

## When something goes wrong

- **"Accessibility permission needed"**: turn Pomodoro on in System Settings ▸
  Privacy & Security ▸ Accessibility, then choose the option again. If it is on
  there already, the app was probably rebuilt with another signature: remove it
  from the list and add it again.
- **"Do Not Disturb could not be switched"**: the message says which step
  failed. The option is turned off so that it does not fail each time. A macOS
  update may have changed Control Center; [BUILD.md](BUILD.md) has a tool to
  check that.
