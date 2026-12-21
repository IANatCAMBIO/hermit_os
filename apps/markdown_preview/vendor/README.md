# Vendored libraries

Third-party JavaScript the viewer page (`resources/viewer.html`) loads,
kept as published. The Makefile copies each library into the bundle's
`Contents/Resources/vendor/`, with its licence beside it as
`LICENSE.<library>`; nothing is fetched at build or run time.

| Folder | Upstream | Version | File taken | Licence | Local changes |
|---|---|---|---|---|---|
| `marked/` | <https://github.com/markedjs/marked> (npm `marked`) | 18.1.2 | `lib/marked.umd.js`, as `marked.js` | MIT (`marked/LICENSE`, which also carries the original Markdown licence) | none |
| `mermaid/` | <https://github.com/mermaid-js/mermaid> (npm `mermaid`) | 12.2.0 | `dist/mermaid.min.js`, as `mermaid.js` | MIT (`mermaid/LICENSE`) | none |

## Updating

`npm pack marked mermaid` in an empty scratch folder, extract both
tarballs, copy the files named above over `marked/marked.js` and
`mermaid/mermaid.js`, copy each package's licence over the folder's
`LICENSE`, and update the version column here and in `BUILD.md`.
