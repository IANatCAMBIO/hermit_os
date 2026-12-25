# Santa Cam

Santa Cam watches a room through the Mac's camera and takes a picture when
something large moves in it: Santa Claus, delivering presents. Everything
happens on the Mac, and the pictures stay there.

## Quickstart

**Prerequisites**

- macOS 14 (Sonoma) or later, and a camera
- Xcode Command Line Tools: `xcode-select --install`

**Clone and build.** The app compiles in the shared interface module from
`lib/` in the Hermit OS repository:

```sh
git clone https://github.com/IANatCAMBIO/hermit_os.git
cd hermit_os/apps/santa_cam
make install
```

| Command | What it does |
|---|---|
| `make` | build `SantaCam.app` in this folder |
| `make run` | build, then launch |
| `make install` | build, then install to `~/Applications` |
| `make test` | release checks; none opens the camera |
| `make clean` | remove `build/` and the bundle |

See [BUILD.md](docs/BUILD.md) for the toolchain and the test targets.

## First run

1. Open **SantaCam** from `~/Applications` and allow it to use the camera.
   Signed with a certificate, the app keeps that permission when it is
   rebuilt; signed ad hoc, it asks again.
2. Plug the Mac in, leave the lid open, and point the camera at the tree.
3. Leave a light on, such as the tree's. The camera cannot see in the dark.
4. Click **Take a Test Photo**, then **Show Photos**, to check the view.
5. Click **Start Watching** (the moon) and leave the room within 20 seconds.
   Turn the screen's brightness all the way down so that it does not give
   the Mac away. The camera's green light stays on; macOS does not let an
   app turn it off.

The app changes nothing on the system.

## Uninstalling

1. Quit Santa Cam and delete `~/Applications/SantaCam.app`.
2. Delete the pictures in `~/Pictures/Santa Cam` if you do not want them.
3. To remove the window's position and the camera permission:

   ```sh
   defaults delete io.camb.hermit.santa_cam
   tccutil reset Camera io.camb.hermit.santa_cam
   ```

## Features

- **Large things only** — a person sets it off; a cat across the room
  should not
- **Recognises people** — macOS's own person detection catches one who is
  too far away to look large
- **Learns the room** — blinking tree lights and changes of exposure are
  not visitors
- **Time to leave** — it waits 20 seconds, so it does not photograph you
- **Stays awake** — the Mac does not go to sleep by itself while watching

How it decides is in [USER_GUIDE.md](docs/USER_GUIDE.md).

## License

BSD 3-Clause, with the rest of Hermit OS ([LICENSE](../../LICENSE)).
