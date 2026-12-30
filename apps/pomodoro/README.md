# Pomodoro

<img src="docs/images/screenshot.png" alt="Pomodoro's window: a tomato timer over 25:00 and a Start button" width="214">

Pomodoro is a small timer for the Pomodoro technique: 25 minutes of work,
a 5-minute break, and again. Unlike the timer in macOS's Clock, it goes on to
the break by itself, logs what you have finished on a task of the Tasks app,
and can keep Do Not Disturb on while you work.

## Quickstart

**Prerequisites**

- macOS 14 (Sonoma) or later
- Xcode Command Line Tools: `xcode-select --install`
- SQLite and pkgconf: `sudo port install sqlite3 pkgconf` with
  [MacPorts](https://www.macports.org)

**Clone and build.** The app compiles in the shared modules from
`lib/` in the Hermit OS repository:

```sh
git clone https://github.com/IANatCAMBIO/hermit_os.git
cd hermit_os/apps/pomodoro
make install
```

| Command | What it does |
|---|---|
| `make` | build `Pomodoro.app` in this folder |
| `make run` | build, then launch on made-up tasks, not yours |
| `make install` | build, then install to `~/Applications` |
| `make test` | release checks; none touches your options or Do Not Disturb |
| `make clean` | remove `build/` and the bundle |

See [BUILD.md](docs/BUILD.md) for the toolchain and the test targets.

## First run

Open **Pomodoro** from `~/Applications` and press **Start**, or Return. If you use Tasks, choose above it what you
are working on; without Tasks there is no such menu, and the timer works the
same.

It needs no permission until you turn on **Do Not Disturb During Pomodoros**.
macOS then asks for the **Accessibility** permission, because the app has to
work Control Center for you. Turn Pomodoro on in System Settings ▸ Privacy &
Security ▸ Accessibility, then choose the option again. Signed with a
certificate, the app keeps the permission when it is rebuilt; signed ad hoc,
it has to be given again.

## Uninstalling

1. Quit Pomodoro, which turns off Do Not Disturb if the app had turned it on,
   and delete `~/Applications/Pomodoro.app`.
2. To remove the options, the task chosen, the window's position and the permission:

   ```sh
   defaults delete io.camb.hermit.pomodoro
   tccutil reset Accessibility io.camb.hermit.pomodoro
   ```

## Features

- **Breaks start by themselves** — the next pomodoro waits for you
- **Knows your tasks** — choose one, and each pomodoro you finish is logged on
  it; Tasks shows the total
- **Do Not Disturb while you work** — off again for the break, on pausing and
  on quitting; if you had it on yourself, it stays on
- **A tomato that turns** — its marks run out as the time does
- **Minimizes to the menu bar** — a tomato with the time left beside it
- **Ticking**, if you like it — silent in the breaks
- **Keeps time** through the Mac's sleep and changes of the clock

The details are in [USER_GUIDE.md](docs/USER_GUIDE.md).

## License

BSD 3-Clause, with the rest of Hermit OS ([LICENSE](../../LICENSE)), except
the ticking sound, `resources/ticking.mp3`. That is
`freesound_community-ticking-timer-65220.mp3`, by freesound_community, and
stays under the terms it was published with.
