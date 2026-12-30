# Pomodoro — User Guide

The full reference. See [README.md](../README.md) to install it and
[BUILD.md](BUILD.md) to build it.

- [The timer](#the-timer)
- [In the menu bar](#in-the-menu-bar)
- [Tasks](#tasks)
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

## In the menu bar

**Minimize** (⌘M, or the yellow button) puts the window away in the menu bar:
a tomato, and the time left beside it. The timer goes on, and Pomodoro leaves
the Dock and ⌘Tab unless Settings is open. Hover to see which phase it is, and
whether it is paused.

- **Click** it to have the window back.
- **Right-click** it for a menu: Start or Pause, Reset, Show Pomodoro,
  Settings, About and Quit.

While the window is open there is nothing in the menu bar.

## Tasks

The menu above **Start** lists the open tasks and subtasks of the Tasks app:
those In Progress first, then the New ones, each by due date. Choose the one
you are working on. Each pomodoro that runs to its end is logged on the task
chosen at that moment, as 25 minutes; one that is reset is not logged. With
**No Task** nothing is.

Tasks shows the total in the task's editor, such as "3 pomodoros, 1h 15m". A
task's total includes its subtasks'.

The choice is remembered. A task that is completed or deleted is let go, and
the menu goes back to No Task. The list is read when the app opens and each
time it comes to the front.

The tasks are in the shared Hermit OS database, which the Database Manager
makes. Without that database there is no menu, and the timer works the same.

To do without tasks, turn off **Choose a task to work on** in Settings: the
menu goes, and nothing is logged. The task chosen is still chosen when you
turn it on again.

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
Dock icon bounces once if another app is in front and the app is in the Dock. **Ticking Sound** adds the
ticking of a kitchen timer during pomodoros.

## Commands

| Command | Shortcut | In the toolbar |
|---|---|---|
| Start / Pause | ⌘R, or Return | no: the large button |
| Reset | ⇧⌘R | yes |
| Do Not Disturb During Pomodoros | ⌘D | the moon, filled when on |
| Ticking Sound | ⌘T | the speaker, struck through when off |
| Settings… | ⌘, | no |
| Minimize to the menu bar | ⌘M | no |
| Close (and quit) | ⌘W | no |

## Settings and where they are kept

Settings has the options, which take effect at once. Do Not Disturb and the
ticking are off at first, and are in the Timer menu and the toolbar too; the
menu of tasks is on at first. They are kept in the preferences domain
`io.camb.hermit.pomodoro`:

| Key | Option |
|---|---|
| `do_not_disturb` | Do Not Disturb During Pomodoros |
| `ticking` | Ticking Sound |
| `tasks` | Choose a task to work on |
| `task` | the task chosen, by its number in the database; 0 for none |

The pomodoros logged are in the shared database, not here, and are in its
backups.

## When something goes wrong

- **The menu of tasks is missing**: it is turned off in Settings, or there is no
  Hermit OS database, or it cannot be read. If it is on and other Hermit OS
  apps work, this one was probably built at another time: install them all again from the same copy of the repository.
- **"The pomodoro was not logged on its task"**: the message says why. The
  timer goes on.
- **"Accessibility permission needed"**: turn Pomodoro on in System Settings ▸
  Privacy & Security ▸ Accessibility, then choose the option again. If it is on
  there already, the app was probably rebuilt with another signature: remove it
  from the list and add it again.
- **"Do Not Disturb could not be switched"**: the message says which step
  failed. The option is turned off so that it does not fail each time. A macOS
  update may have changed Control Center; [BUILD.md](BUILD.md) has a tool to
  check that.
