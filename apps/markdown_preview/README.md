# Markdown Preview

Markdown Preview is a small, read-only viewer for Markdown files, for the
files Quick Look on macOS shows as plain text. It draws GitHub-style
Markdown and Mermaid diagrams, works offline, and redraws when the file
changes on disk.

## Quickstart

**Prerequisites**

- macOS 14 (Sonoma) or later
- Xcode Command Line Tools: `xcode-select --install`

**Clone and build.** The app compiles in the shared interface module from
`lib/` in the Hermit OS repository:

```sh
git clone https://github.com/IANatCAMBIO/hermit_os.git
cd hermit_os/apps/markdown_preview
make install
```

`make install` builds the bundle and copies it to `~/Applications/MarkdownPreview.app`
(per user; no `sudo`). Re-running it replaces the previous copy.

| Command | What it does |
|---|---|
| `make` | build `MarkdownPreview.app` in this folder |
| `make run` | build, then launch |
| `make install` | build, then install to `~/Applications` |
| `make test` | release checks: a warning-free build and the interface check |
| `make clean` | remove `build/` and the bundle |

See [BUILD.md](docs/BUILD.md) for the toolchain and the test targets.

## First run

Open **MarkdownPreview** from `~/Applications` and choose a file, or open one
from Terminal: `open -a MarkdownPreview file.md`. To have Markdown files open
in it by default, select one in the file manager, Get Info ▸ Open with.

It asks for no permission of its own, changes nothing on the system, and
stores only the font you choose. macOS may ask once before it reads a folder
such as Documents or Downloads.

## Uninstalling

1. Quit Markdown Preview and delete `~/Applications/MarkdownPreview.app`.
   macOS goes back to the previous app for Markdown files.
2. To remove the stored font as well:

   ```sh
   defaults delete io.camb.hermit.markdown_preview
   ```

## Features

Compared with Quick Look:

- **Rendered as on GitHub** — tables, task lists, code blocks, heading
  anchors
- **Mermaid diagrams** drawn from fenced ` ```mermaid ` blocks
- **Follows the file** — redraws, keeping your place, when you come back to
  it after an edit
- **Links work** — another Markdown file opens in the same window, a web
  page in the browser, any other file is shown in its folder
- **Your font and size**, for every window at once
- **Safe to open anything** — scripts, frames, forms and styles in a
  document are left out, and the page can load nothing but images

Everything in detail is in [USER_GUIDE.md](docs/USER_GUIDE.md).

## License

BSD 3-Clause, with the rest of Hermit OS ([LICENSE](../../LICENSE)).
