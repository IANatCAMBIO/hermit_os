# Solitaire

Solitaire is a small Klondike game for macOS, which has none of its own, in
the style of classic Microsoft Solitaire. It is meant to sit in a corner
while you do something else: it is small, it takes clicks without coming to
the front, and its clock stops when you look away.

## Quickstart

**Prerequisites**

- macOS 14 (Sonoma) or later
- Xcode Command Line Tools: `xcode-select --install`

**Clone and build.** The app compiles in the shared interface module from
`lib/` in the Hermit OS repository:

```sh
git clone https://github.com/IANatCAMBIO/hermit_os.git
cd hermit_os/apps/solitaire
make install
```

`make install` builds the bundle and copies it to `~/Applications/Solitaire.app`
(per user; no `sudo`). Re-running it replaces the previous copy.

| Command | What it does |
|---|---|
| `make` | build `Solitaire.app` in this folder |
| `make run` | build, then launch |
| `make install` | build, then install to `~/Applications` |
| `make test` | release checks: a warning-free build and the tests of the rules |
| `make clean` | remove `build/` and the bundle |

See [BUILD.md](docs/BUILD.md) for the toolchain and the test targets.

## First run

Open **Solitaire** from `~/Applications` and click the deck. It asks for no
permission, changes nothing on the system and has nothing to configure.

## Uninstalling

1. Quit Solitaire and delete `~/Applications/Solitaire.app`.
2. To remove the high scores, the draw mode and the window's position too:

   ```sh
   defaults delete io.camb.hermit.solitaire
   ```

## Features

- **Draw three or draw one**, remembered between games
- **Microsoft Solitaire's Standard scoring**, with its time bonus, and your
  three best games
- **A clock that pauses** when you switch to another app
- **Plays in the background** — a click works without bringing the window
  forward
- **The cascade** when you win
- **Idle when you are** — no work at all while the window is in the
  background

The rules, the scoring and every shortcut are in
[USER_GUIDE.md](docs/USER_GUIDE.md).

## License

BSD 3-Clause, with the rest of Hermit OS ([LICENSE](../../LICENSE)).
