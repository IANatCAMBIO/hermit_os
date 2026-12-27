# Markdown Preview — User Guide

The full reference. See [README.md](../README.md) to install it and
[BUILD.md](BUILD.md) to build it.

- [Opening files](#opening-files)
- [What is drawn](#what-is-drawn)
- [Links and images](#links-and-images)
- [Following changes](#following-changes)
- [The font](#the-font)
- [What a document may do](#what-a-document-may-do)
- [Keyboard shortcuts](#keyboard-shortcuts)
- [Where settings are kept](#where-settings-are-kept)

## Opening files

Use ⌘O, the toolbar's Open button, a drop on the Dock icon, or
`open -a MarkdownPreview file.md`. Each file has its own window; a file that
is already open is brought to the front, not opened twice. Closing the last
window quits the app.

There is no editing: open the file in an editor beside it.

## What is drawn

GitHub-style Markdown: headings, tables, task lists, code blocks, quotes,
and the harmless HTML GitHub allows, such as `<details>`. A fenced
` ```mermaid ` block is drawn as a diagram. The colours follow the system's
light or dark appearance. Pinch to zoom; text can be selected and copied.

Both libraries that do this (`marked` and `mermaid`) are inside the app, so
it works offline.

## Links and images

- A relative link or image is looked up from the file's own folder.
- A link to another `.md` file opens in the same window.
- `#anchor` links scroll to the heading, named as on GitHub.
- A web link opens in the browser.
- A link to any other file shows it in its folder, in the Files app (the
  Finder when Files is not installed).

## Following changes

When you switch back to Markdown Preview after the file was changed, it is
drawn again at the same scroll position. **Reload** (⌘R, or the toolbar's
button) does it at once.

## The font

View ▸ **Font…** (⌘T) opens the system's font panel. The choice applies to
every open window at once and is remembered. Only the family and the size
are used: a bold or italic face selects its family, since headings and
emphasis have weights of their own. Code keeps its monospace font and
follows the size.

View ▸ **Use Default Font** goes back to the system font at 16 px.

## What a document may do

Raw HTML in a file is limited to formatting, links and images. Scripts,
styles, frames and forms are left out, and the page's own policy blocks
whatever might get past that. Mermaid runs in its `strict` security level.

Images on the web **are** fetched, so the server that holds one sees that
the file was opened.

## Keyboard shortcuts

| Shortcut | Action |
|---|---|
| ⌘O | Open… |
| ⌘R | Reload |
| ⌘T | Font… |
| ⌘C / ⌘A | Copy / Select All |
| ⌘W | Close the window; closing the last one quits |

## Where settings are kept

The font is the only setting, in the preferences domain
`io.camb.hermit.markdown_preview`. Deleting it is the same as Use Default
Font:

```sh
defaults delete io.camb.hermit.markdown_preview
```

The app's icon is a rendering of Apple's Preview icon, for personal use:
replace `resources/app_icon.png` before giving the app to anyone.
