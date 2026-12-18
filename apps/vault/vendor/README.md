# vendor — the libraries Vault compiles in

MacPass fetched these with Carthage and git submodules, as prebuilt
frameworks. Vault keeps their sources here as plain files, at the versions
MacPass 0.8.2 pinned, and the Makefile compiles them into the app. Each
folder keeps its upstream license and README.

| Folder | Upstream | Version | License |
|---|---|---|---|
| `keepasskit/` | [MacPass/KeePassKit](https://github.com/MacPass/KeePassKit) — reads and writes KeePass databases | 3.3.2 | GPL 3.0 (`keepasskit/LICENSE`; ChaCha20, TwoFish under `keepasskit/Licenses`) |
| `argon2/` | [P-H-C/phc-winner-argon2](https://github.com/P-H-C/phc-winner-argon2), KeePassKit's submodule — the Argon2 key derivation | `b31aa32` | CC0 / Apache 2.0 (`argon2/LICENSE`) |
| `kissxml/` | [MacPass/KissXML](https://github.com/MacPass/KissXML) — XML for KeePassKit | `503fc01` | MIT (`kissxml/LICENSE.txt`) |
| `transformerkit/` | [MacPass/TransformerKit](https://github.com/MacPass/TransformerKit) — value transformers | `3232b04` | MIT (`transformerkit/LICENSE.md`) |
| `hnhui/` | [mstarke/HNHUi](https://github.com/mstarke/HNHUi) — text fields, secure fields, scroll views | 6.0.1 | MIT (`hnhui/README.md`, `hnhui/Licenses`) |
| `ddhotkey/` | [mstarke/DDHotKey](https://github.com/mstarke/DDHotKey) — the global Auto-Type shortcut | `a996a0a` | permissive, in each source file and `ddhotkey/README.markdown` |

Only what the app builds is kept: no Xcode projects, test suites, sample
apps, Swift packages or podspecs. Argon2 keeps the reference
implementation KeePassKit compiled (`argon2.c core.c encoding.c ref.c
thread.c blake2/blake2b.c`).

## Local changes

Vendored code is otherwise as published, so it can be compared with
upstream and updated. Every change made here:

- **TransformerKit**: `@import Darwin.Availability;`, `@import Darwin.C.time;`
  and `@import Darwin.C.xlocale;` became `#include <Availability.h>`,
  `<time.h>` and `<xlocale.h>`. The macOS SDK no longer has those Darwin
  submodules.
- **KeePassKit**: its localized strings are looked up in the table
  `KeePassKit` (`NSLocalizedStringFromTableInBundle(…, @"KeePassKit", …)`)
  instead of the default table. Built as a framework, KeePassKit had a
  bundle and a `Localizable.strings` of its own; compiled into Vault, its
  "bundle" is Vault's, so the Makefile installs KeePassKit's strings as
  `KeePassKit.strings` beside Vault's own.

Warnings in vendored code are upstream's: the Makefile builds it with
`-Wall` less the kinds it raises (listed with reasons there), not with
Vault's stricter flags.
