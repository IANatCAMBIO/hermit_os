# vendor — LuLu's engine

| Folder | Upstream | Version | License |
|---|---|---|---|
| `lulu/` | [objective-see/LuLu](https://github.com/objective-see/LuLu) — the network extension and what it shares with its app | 4.6.0 (`e6ebfb9`) | GPL 3.0 ([LICENSE.lulu](../LICENSE.lulu)) |

`Extension/` and `Shared/` keep upstream's layout and names. Not copied: the
app and its nibs, the Xcode project, images, translations, property lists
and entitlements, and the network monitor.

## Local changes

The code is otherwise as published, so it can be compared with upstream and
updated.

- **Names** (`Shared/consts.h`): the bundle identifiers and the data folder
  come from `src/identity.h`.
- **Whom the extension answers** (`Extension/XPCListener.m`): a program with
  Sparrow's identifier and the extension's own certificate
  (`src/peer_requirement.m`), where upstream names Objective-See's Developer
  ID. Without a certificate the listener does not start.
- **Self-defense removed** (`Extension/SelfDefense.[hm]`; its calls in
  `main.[hm]`, `Preferences.m`, `XPCDaemon.m`, `Shared/XPCDaemonProto.h`,
  `consts.h`): it rests on Objective-See's team identifier and on the
  Endpoint Security entitlement.
- **Interface helpers removed** (`Shared/utilities.[hm]`): `toggleMenu`,
  `makeModal`, `toggleLoginItem`, `loadFramework`, `isDarkMode`, `showAlert`,
  `applyGlass`, `launchedByUser`, `fadeOut` and `getIconForProcess`. Only
  upstream's app used them.
- **Exported keys are escaped** (`Shared/Rule.m`, `toJSON`): a program whose
  path has a quotation mark made a file that could not be read.
