# Markdown Preview

A small, read-only macOS viewer for markdown files. No editing: open a file,
read it rendered, and it redraws when the file changes on disk. Fenced
` ```mermaid ` blocks are drawn as diagrams. Light and dark mode follow the
system.

## Features

- GitHub-style rendering (tables, task lists, code blocks) via `marked`.
- Mermaid diagrams via `mermaid`, both bundled in the app: works offline.
- Relative images and links resolve against the file's folder; links to other
  `.md` files open in the same window; web links open in the browser, and
  links to any other file show it in Finder.
- In-page `#anchor` links scroll to the heading.
- Re-renders (keeping the scroll position) when you switch back to the app
  after the file changed, or with Reload.
- Pinch to zoom; select and copy text.
- Pick the body font and size (View > Font…); code blocks stay monospace and
  follow the chosen size.

## Usage

| Action | How |
|---|---|
| Open a file | ⌘O, the toolbar's Open button, drop on the Dock icon, or `open -a MarkdownPreview file.md` |
| Reload | ⌘R or the toolbar button |
| Choose the font | ⌘T, or View > Font… |
| Back to the default font | View > Use Default Font |
| Close window | ⌘W (closing the last window quits) |

A file that is already open is brought to the front, not opened twice.

The font applies to every open window at once and is remembered between runs.
Only the family and size are taken from the font panel: a bold or italic face
there selects its family, since headings and emphasis set their own weight.
With no font chosen the macOS system font is used, at 16 px.

## Installation

Prerequisites: macOS 14+ and the Xcode command line tools (`xcode-select
--install`). See [BUILD.md](docs/BUILD.md).

```sh
make install     # builds and copies MarkdownPreview.app to ~/Applications
```

`make run` builds and opens it from this folder. First run: the open panel
appears; choose a markdown file.

The only stored setting is the chosen font, in the app's preference domain:

```sh
defaults delete io.camb.hermit.markdown_preview   # same as View > Use Default Font
```

## Notes

- Raw HTML in a markdown file is limited to formatting, links and images, as
  on GitHub: scripts, styles, frames and forms are left out, and the page
  loads nothing but images. Images on the web are fetched, so their server
  sees that the file was opened. Mermaid runs in its `strict` security level.
- The icon is a rendering of the macOS Preview app's icon (Apple's artwork),
  kept in `resources/app_icon.png` for personal use; replace that file
  before sharing the app.
