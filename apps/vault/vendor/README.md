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

- **KeePassKit, file format** (to KeePassXC's rules):
  - `KPKTree` gains `fileVersion`, the version of the file the tree was
    read from (set in `KPKUnarchiver`, kept by `-copy`; Vault updates it
    when it saves), and `kdbxWriteVersion`, the highest of KDBX 3.1,
    `minimumVersion` and a KDBX `fileVersion`. `KPKKdbxArchiver` and
    `KPKXmlTreeWriter` write that version, so saving never writes an
    older KDBX version than the file had. Upstream wrote
    `minimumVersion` alone: a KDBX 4.x file on AES-KDF with nothing else
    new was saved back as 3.1.
  - An entry's or group's previous parent group (`PreviousParentGroup`)
    counts toward KDBX 4.1 in `-[KPKEntry minimumVersion]` and `-[KPKGroup
    minimumVersion]`, and `KPKXmlTreeWriter` writes it for entries too, in
    4.1 files only. Upstream read it for entries but never wrote it, and
    wrote it (often empty) for groups in every version.
  - Argon2's default parameters (`KPKArgon2Default*`, which
    `defaultParameters` returns) are 64 MiB, 30 passes and 4 lanes, for
    1 MiB, 2 and 2 upstream: KeePassXC's memory and lanes, and about
    0.4 s on an Apple M1 with this reference build.
  - `-[KPKArgon2DKeyDerivation iterationsForDelay:completionHandler:]`
    measures the iterations that take a given time at the key
    derivation's own memory and threads (KeePassXC's benchmark), for
    Database Settings' Generate Parameters. Upstream had no Argon2
    benchmark; its abstract `+parametersForDelay:` still asserts for
    Argon2.

- **KeePassKit, placeholders**: `KPKCommandParser` generates the
  `{HMACOTP}` value only when the text holds that placeholder. Upstream
  did it for every text it evaluated, which moved the entry's counter on
  each time.

Warnings in vendored code are upstream's: the Makefile builds it with
`-Wall` less the kinds it raises (listed with reasons there), not with
Vault's stricter flags.
