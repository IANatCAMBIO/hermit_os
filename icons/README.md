# Icons

The master picture of every app's icon, kept for reuse: `<app>.png`, named
for the app's folder under `apps/`, on a transparent background, and
`<app>.icns`, the same picture packed for macOS. `vault_key` is the icon of
Vault's key files.

| Picture | Size |
|---|---|
| `appcleaner`, `audit`, `browser`, `drives`, `files`, `hermit_db`, `pomodoro`, `shepherd`, `solitaire`, `sparrow`, `tasks`, `vault` | 2048 px |
| `markdown_preview`, `santa_cam` | 1024 px |
| `notes`, `vault_key` | 800 px |
| `go_fish` | 512 px |

An app builds its icon from its own `resources/app_icon.png`, not from
here. To change an icon:

1. Replace `icons/<app>.png` and run `make -C icons`, which packs every
   `.icns` whose picture is newer.
2. Put the picture in the app at 1024 px:
   `sips -z 1024 1024 icons/<app>.png --out apps/<app>/resources/app_icon.png`
   (Vault's key icon is `apps/vault/resources/key_file_icon.png`).
3. Audit, Vault and Sparrow only: remake `apps/<app>/resources/menu_bar_icon.png`,
   the same picture cropped to its edges at 128 px. Vault's menu bar item and Browser's
   Vault button use it. The Database Manager's is the lantern without its
   glow.

Drives' and Pomodoro's are drawn by programs, with `lib/icon_draw`:
`make -C apps/drives icon` (or `apps/pomodoro`) does all of this,
and draws the menu bar icon of Drives, the cask without the cloud.

The Markdown Preview icon is a rendering of Apple's Preview icon, for
personal use only.
