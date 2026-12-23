# Building Markdown Preview

The goals every Hermit OS app has (building, signing, `install`, `clean`,
`test-build`) come from `lib/make/app.mk`, whose first comment lists what an
app's Makefile can set; this app's own Makefile holds the rest.

## Toolchain

- macOS 14 or later, Xcode command line tools (`clang`, `codesign`, `plutil`).
- Objective-C with ARC, AppKit and WebKit. No Xcode project, no nibs.
- Compiled with `-Wall -Wextra -Werror=unguarded-availability`,
  `-mmacosx-version-min=14.0`; a build has zero warnings.

## Dependencies

Two JavaScript libraries are vendored in `vendor/` (one folder each, with
its licence; `vendor/README.md` records upstream, version and local changes)
and copied into the bundle's `Contents/Resources/vendor/`; nothing is
fetched at build or run time.

| File | Source | Version |
|---|---|---|
| `marked.js` | npm `marked`, `lib/marked.umd.js` | 18.1.2 |
| `mermaid.js` | npm `mermaid`, `dist/mermaid.min.js` | 12.2.0 |

To update, `npm pack marked mermaid` in an empty scratch folder, extract, and
copy those two files over `vendor/marked/marked.js` and
`vendor/mermaid/mermaid.js` (keep each folder's `LICENSE` and
`vendor/README.md` current too).

## Targets

| Target | Behaviour |
|---|---|
| `make` | build `MarkdownPreview.app` in this folder (incremental) |
| `make run` | build, then open |
| `make install` | build, stop a running installed copy, copy to `~/Applications`, reopen if it was running. No sudo |
| `make clean` | remove `build/` and the bundle |
| `make test` | `test-build` and `test-ui` |

`test-build` checks for zero warnings, a valid plist, the resources and the
signature; `test-ui` shows a hostile document in the real window and checks
that nothing in it runs or takes the window elsewhere, and that Markdown and
diagrams are still drawn and that a chosen font reaches the page. The app is a
thin shell round its page, so there is nothing to test without one. Neither is
part of `make`, `run` or `install`.

## Layout

- `src/main.m` — app delegate, menus, open panel, file-open events.
- `src/preview_window.{h,m}` — window, toolbar, WKWebView, reload logic, the
  font panel and the menu actions behind it.
- `src/font_pref.{h,m}` — the chosen body font, in NSUserDefaults.
- `resources/viewer.html` — page, styles and the content security policy.
- `resources/viewer.js` — its script: `render(md, base)` draws markdown and
  mermaid blocks, `sanitize(root)` limits the HTML in them,
  `set_font(family, size)` restyles the page.
- `resources/Info.plist`, `VERSION` — bundle metadata (version is injected).
- `resources/app_icon.png` — 1024 px icon; the shared
  `lib/make/app_icon.mk` turns it into `build/app_icon.icns` with `sips` and
  `iconutil`.
- `vendor/` — the third-party scripts, as published (`vendor/README.md`).

## Platform notes

- Signing uses the first "Apple Development" identity in the keychain, else
  ad hoc; override with `make CODESIGN_IDENTITY="…"`.
- The viewer page is loaded with read access to `/` so images beside the
  markdown file can load.
