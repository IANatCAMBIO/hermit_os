# Sparrow

![Sparrow's rules window](docs/images/screenshot.png)

Sparrow is a firewall for outgoing connections. The one built into macOS
checks only what comes in; Sparrow asks before a program connects out for
the first time, and remembers the answer as a rule. A click on the sparrow in
the menu bar shows what every program is connected to. It is a fork of
[LuLu](https://github.com/objective-see/LuLu): LuLu's engine, with an
interface of its own.

## Quickstart

You need:

- macOS 14 or later, and the Xcode Command Line Tools: `xcode-select --install`
- **System Integrity Protection off.** macOS otherwise loads only network
  extensions signed with an entitlement that Apple grants to paying
  developers. This makes the Mac less safe: read
  [Disabling SIP](../../docs/DISABLING_SIP.md) first. If you keep SIP on, use
  LuLu itself, which is signed.

```sh
git clone https://github.com/IANatCAMBIO/hermit_os.git
cd hermit_os/apps/sparrow
make cert                          # once; asks for your login password
systemextensionsctl developer on   # once; asks for an administrator's password
make install
```

| Command | What it does |
|---|---|
| `make cert` | once: make the certificate Sparrow is signed with |
| `make` | build `Sparrow.app` |
| `make run` | build and open it |
| `make install` | install to `/Applications`, restarting a running copy |
| `make test` | the release checks |
| `make clean` | delete what was built |

[docs/BUILD.md](docs/BUILD.md) has the details.

## First run

Open `/Applications/Sparrow.app`. A sparrow appears in the menu bar, and
Sparrow asks what may connect without a question. Choose **Turn On**, then:

1. macOS says that an extension was blocked. Allow it in **System Settings ▸
   General ▸ Login Items & Extensions ▸ Network Extensions**.
2. macOS asks whether Sparrow may filter network content. Choose **Allow**.

The first hour brings the most questions. Turn on **Settings ▸ General ▸
Start Sparrow at login**, as it can only ask while it is running.

Do not run it beside LuLu: both would ask about every connection. Export
LuLu's rules, turn LuLu off, and import them here (**Rule ▸ Import Rules…**).

## Uninstalling

1. Choose **Settings ▸ General ▸ Uninstall…**. It deletes the rules and
   settings, and removes the filter, the extension and the login item from
   macOS.
2. Move `/Applications/Sparrow.app` to the Trash. Window sizes, the list of
   malicious addresses and the report of a summary Claude could not give stay
   behind; to delete them too:

   ```sh
   defaults delete io.camb.hermit.sparrow
   rm -rf ~/Library/Caches/io.camb.hermit.sparrow ~/Library/Logs/Sparrow
   ```

3. If nothing else needs it, run `systemextensionsctl developer off`, turn
   SIP on again, and delete the certificate "Sparrow Dev" in Keychain Access.

## Features

- **Shows every connection**: which program, where to, and how much it has
  received and sent, live. It reads the kernel's own counts, and only while
  the window is open.
- **Warns of known threats.** A question about an address on a public list of
  malicious ones says so, before you answer.
- **Asks once.** Each question shows where a program connects, who signed it
  and what started it. The answer can cover all its connections or one
  address, for good, for an hour or until it quits.
- **Rules you can read**: one table to search, sort, edit and switch off,
  by program, address, range, pattern or port.
- **Profiles**: separate rules and settings for home and for a café.
- **Block and allow lists**, from a file or an address on the web.
- **Passive mode** that never asks, and **block mode** that stops everything.
- **Quiet**: it checks for no updates, and sends nothing about your
  connections unless you click for it: a link to VirusTotal, a connection's
  place on a map, or a summary of it by Claude. The list of threats is
  downloaded once a day and searched on your Mac.

[docs/USER_GUIDE.md](docs/USER_GUIDE.md) is the full reference.

## License

Sparrow's own code is BSD 3-Clause, with the rest of Hermit OS
([LICENSE](../../LICENSE)), copyright © 2026 Ian Campbell. The engine in
`vendor/lulu` is LuLu's, copyright © Objective-See, and stays under GPL 3.0
([LICENSE.lulu](LICENSE.lulu)); so the built app, which contains it, is
under GPL 3.0 as a whole.
