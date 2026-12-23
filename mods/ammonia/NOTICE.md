# Ammonia — authorship and terms

This folder is a modified copy of **Ammonia**, a macOS tweak loader, from
<https://github.com/CoreBedtime/ammonia>. It is included in Hermit OS so
the mods beside it can be built and loaded.

## Authors

- **CoreBedtime** (also committing as *bedtime*) — the original author of
  Ammonia: the loader, `libinfect`, `opener`, the build and packaging
  scripts.
- **ChristopherA8** — `uninstaller.sh`.
- **IANatCAMBIO** — the Hermit OS changes: the allowlist (`ammonia.allowlist`,
  `ammonia.allowlist.sample`, `docs/WHITELISTS.md`), the hardening in
  `ammonia/main.m`, `libinfect/`, `opener/` and the scripts,
  `docs/RELEASE_NOTES.md` and `docs/LOADER_INHERITANCE_NOTES.md`.

`libinfect/frida-gum.h` is the public header of
[Frida Gum](https://github.com/frida/frida-gum), distributed under the
wxWindows Library Licence 3.1. The Frida binaries themselves
(`libfrida-gum-*.a`, `fridagum.dylib`) are not in this repository:
`setup_frida.sh` downloads them.

## Terms

The upstream Ammonia repository publishes **no license**. Its code is
therefore not under the BSD 3-Clause license that covers the rest of
Hermit OS: all rights to the original code remain with its authors.
