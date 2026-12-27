# Building Solitaire

The goals every Hermit OS app has (building, signing, `install`, `clean`,
`test-build`) come from `lib/make/app.mk`, whose first comment lists what an
app's Makefile can set; this app's own Makefile holds the rest.

## Toolchain

- macOS 14 (Sonoma) or later; the deployment target is 14.0.
- Apple clang from the Xcode Command Line Tools (tested with Apple clang
  21). The full Xcode IDE is not needed.
- Frameworks: AppKit and QuartzCore (both part of macOS). No third-party
  libraries.

## Layout

| Path                 | What                                              |
|----------------------|---------------------------------------------------|
| `src/game.[ch]`      | Klondike rules and Standard scoring values in plain C. No AppKit. |
| `src/card_images.[hm]` | The 53 cards: each card's Unicode character rendered once into a shared 8-bit alpha mask at the highest screen scale. On the board a card is a layer whose white body and edge are layer properties, with a sublayer of the card's colour cut to the mask; the win cascade draws the same body, mask and colour with Core Graphics. The font size (`CARD_FONT_SIZE`, 115 pt) and ink inset (`CARD_LABEL_INSET`, 3 pt) live here; the card size, and so the window size, follow from them. |
| `src/board_view.[hm]`| The table: card layers (plain `CALayer`s showing the shared pictures), click/drag/double-click handling, cursors, score, game clock, one-step undo, Game menu actions. |
| `src/cascade_view.[hm]` | The win animation: a transparent overlay stamping each bouncing card into a never-cleared bitmap to leave the trail. |
| `src/high_scores.[hm]` | Top-three winning scores in the user defaults, and the leaderboard text for the About panel. |
| `src/main.m`         | App delegate, menu bar, window with the score/time status bar. |
| `src/identity.h`     | The app's names, read by the Makefile too.        |
| `tests/unit/game_test.c` | Unit tests for `game.c`.                          |
| `resources/app_icon.png` | The app icon, 1024 px, transparent; `lib/make/app_icon.mk` packs it into `build/app_icon.icns`. |
| `resources/Info.plist` | Bundle metadata; `make` stamps the version.     |
| `VERSION`            | The bundle version; edit it to change it.         |

## Targets

| Target         | Effect                                                    |
|----------------|-----------------------------------------------------------|
| `make`         | Build `Solitaire.app` (objects and `app_icon.icns` go in `build/`), signed with the first "Apple Development" identity in the keychain, else ad hoc. |
| `make run`     | Build and open the app.                                   |
| `make install` | Build and copy the app to `$(INSTALL_DIR)` (default `~/Applications`); a running copy is stopped first and reopened. |
| `make test`    | A from-scratch build without warnings, then the rules unit tests (`make test-unit` runs these alone). |
| `make clean`   | Remove `build/` and `Solitaire.app`.                      |

## Notes

- The card characters are not colour emoji: macOS draws them from a text
  font, so the label's text colour applies (red for hearts and diamonds,
  black for spades and clubs, blue for the card back).
- The cards come from the Apple Symbols fallback font, whose drawn glyph
  sits low inside the system font's line box. Each card is therefore sized
  to the glyphs' measured ink, not to the label's frame, and the label is
  offset so the ink is `CARD_LABEL_INSET` from every edge.
- The board sets `clipsToBounds = YES`: since macOS 14 views don't clip
  by default, and the felt, dragged cards and the cascade would otherwise
  paint over the status bar.
- Built for size: `-Os` with link-time optimisation, and the linker's
  `-dead_strip` and `-x`. `make test-build` fails on any warning; fix
  warnings rather than silencing them.
- Cards are cached as 8-bit masks rather than full-colour pictures: with
  all 52 faces shown that is 24 MB footprint instead of 36 MB, since Core
  Animation also kept its own copy of every colour picture.
- Resource use (measured on macOS 26, Retina): about 20 MB memory at
  launch, and no CPU or wakeups while idle or while the window is in the
  background — the game clock's timer only exists while the window has
  focus.
