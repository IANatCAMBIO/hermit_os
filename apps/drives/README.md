# Drives

![Drives' window, listing five drives, two of them mounted](docs/images/screenshot.png)

Drives shows your Google Drive, and the shared drives you can open, as
folders on your Mac. Files are fetched when you open them and take no space
until then. It takes the place of Google Drive for desktop, and each drive
can be mounted read only.

## Quickstart

**Prerequisites**

- macOS 14.0 (Sonoma) or later
- Xcode Command Line Tools: `xcode-select --install`
- An "Apple Development" certificate in your keychain (see
  [First run](#first-run))
- A Google account, and an OAuth client of your own (free;
  [how to make one](docs/USER_GUIDE.md#the-google-client))

**Clone and build.** Drives needs no libraries:

```sh
git clone https://github.com/IANatCAMBIO/hermit_os.git
cd hermit_os/apps/drives
make install
```

`make install` builds the bundle and copies it to
`~/Applications/Drives.app` (per-user; no `sudo`). A running copy is quit
first and reopened afterwards.

| Command | What it does |
|---|---|
| `make` | build `Drives.app` in this folder |
| `make run` | build, then launch |
| `make install` | build, then install to `~/Applications` (`INSTALL_DIR=/Applications` for every user) |
| `make test` | release checks: a warning-free build, then the unit, feature and interface tests |
| `make clean` | remove the build products and the bundle |

See [BUILD.md](docs/BUILD.md) for the toolchain and test targets.

## First run

1. Launch Drives from `~/Applications`.
2. Enter your Google client in **Settings ▸ Google**.
3. Click **Sign In to Google…** and agree in your browser.
4. Select a drive and click **Mount**.
5. **Allow it in System Settings.** macOS keeps a new app's drives off until
   you do. Drives offers to take you there: under **General ▸ Login Items &
   Extensions**, open **File Providers** and switch Drives on.

**Notifications.** The first time a mount stops answering, macOS asks whether
Drives may notify you.

**Code signing.** The client and your sign-in are in your login keychain, in
an item that only Drives and its extension may read. macOS tells them by
their signature, so an "Apple Development" certificate is needed for them to
be recognised after a rebuild. With an ad-hoc signature macOS may ask for
your keychain password, or refuse the extension.

## Uninstalling

1. In Drives, unmount every drive. This removes their links too, and tells
   you if a change had not reached Google Drive yet.
2. Choose **Drives ▸ Sign Out…**, and switch **Start Drives at login** off in
   Settings.
3. Quit Drives and delete it and what it kept:

   ```sh
   rm -rf ~/Applications/Drives.app ~/Library/Application\ Support/Hermit\ OS/drives
   defaults delete io.camb.hermit.drives
   security delete-generic-password -s io.camb.hermit.drives.google
   ```

4. To withdraw the access you gave it, remove your client under
   [Third-party apps & services](https://myaccount.google.com/connections) in
   your Google account.

Your files in Google Drive are not affected.

## Features

- **Mount only what you need**: My Drive and each shared drive are mounted
  one by one, and stay mounted across restarts.
- **Read only, if you like**: a drive mounted so cannot be changed by
  accident, by you or by any program.
- **Nothing in between**: Drives talks to Google with a client that is yours
  and sends nothing anywhere else.
- **Links where you want them**: put a symbolic link to a drive anywhere, and
  it goes away with the mount.
- **Tells you when a mount is stuck**, and remounts it with one click.
- **See what it costs**: the processor and memory that the mounts use, and
  what macOS logs about them.

Every feature in full: [USER_GUIDE.md](docs/USER_GUIDE.md).

## License

BSD 3-Clause, with the rest of Hermit OS ([LICENSE](../../LICENSE)).
