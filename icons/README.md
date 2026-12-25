# Icons

The master picture of every app's icon, kept for reuse: `<app>.png`, named
for the app's folder under `apps/`, on a transparent background, and
`<app>.icns`, the same picture packed for macOS. `vault_key` is the icon of
Vault's key files.

| Picture | Size |
|---|---|
| `appcleaner`, `browser`, `files`, `hermit_db`, `solitaire`, `sparrow`, `tasks` | 2048 px |
| `markdown_preview`, `shepherd` | 1024 px |
| `notes`, `vault`, `vault_key` | 800 px |
| `go_fish` | 512 px |

An app builds its icon from its own `resources/app_icon.png`, not from
here. To change an icon:

1. Replace `icons/<app>.png` and run `make -C icons`, which packs every
   `.icns` whose picture is newer.
2. Put the picture in the app at 1024 px:
   `sips -z 1024 1024 icons/<app>.png --out apps/<app>/resources/app_icon.png`
   (Vault's key icon is `apps/vault/resources/key_file_icon.png`).
3. Sparrow only: remake `apps/sparrow/resources/menu_bar_icon.png`, the same
   bird cropped to its edges at 128 px, for its menu bar item.

The Markdown Preview icon is a rendering of Apple's Preview icon, for
personal use only.
