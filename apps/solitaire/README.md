# Solitaire

A small Klondike solitaire for macOS, in the style of classic Microsoft
Solitaire, meant to sit in a corner while you work on other things. Cards
are the Unicode playing-card characters (U+1F0A0–U+1F0DE) drawn as labels
on small white cards.

## Playing

- **Click the deck** (top left) to turn over three cards; only the cards
  from the latest draw are fanned. When the deck is empty, click it again
  to turn the waste back over.
- **Control-Shift-click the deck** to turn over just one card, like the
  hidden cheat in Microsoft Solitaire (which used Ctrl-Alt-Shift).
- **Drag** face-up cards between piles. From a tableau column you can drag
  any face-up card together with everything on top of it.
- **Click a face-down card** left on top of a column to turn it over.
- **Double-click** a top card to send it to a foundation.
- The cursor shows what a click will do: a pointing hand over the deck and
  over a face-down card waiting to be turned, an open hand over a card you
  can drag, and a closed hand as soon as you press on one and while dragging.
- Game ▸ **New Game** (⌘N), **Undo** (⌘Z, one step, as in Microsoft
  Solitaire), **Draw Three** (⌘3, the default) / **Draw One** (⌘1).
  Changing the draw mode deals a new game; the choice is remembered.
- Win, and the cards cascade off the foundations, bouncing across the
  table, while a small "Deal again?" panel floats over it: **Yes** (Return)
  deals a new game, **No** (Escape) lets the cascade play out. Click the
  table to cut the cascade short.

## Score and time

The status bar shows Microsoft Solitaire's Standard score and the game
clock, which starts with your first action and stops when you win. The
clock pauses whenever the Solitaire window loses focus, so time spent in
other apps costs nothing.

| Event                               | Points |
|-------------------------------------|--------|
| Waste to tableau                    | +5     |
| Waste or tableau to foundation      | +10    |
| Turn over a tableau card            | +5     |
| Foundation back to tableau          | −15    |
| Recycle the waste, Draw One         | −100   |
| Recycle the waste, Draw Three (after the third pass) | −20 |
| Every 10 seconds of play            | −2     |
| Winning after more than 30 seconds  | +700000 ÷ seconds |

Your three best winning scores (with the date and draw mode) are shown
under **Solitaire ▸ About Solitaire**. A score is recorded when you win, time
bonus included; a win that makes the top three is announced in the
"Deal again?" prompt.

The score never goes below zero. Undo takes back the points of the step it
undoes (but not time penalties).

- The window opens at half your screen's height. Drag the bottom edge to
  make it taller or shorter (the width is fixed). A column longer than the window is cut off at the bottom until
  you make it taller. The window remembers its height and position.
- Clicks work even when the window is not focused, so you can play
  without switching to it first. Closing the window quits.

## Installation

Prerequisites: macOS 14 or later and the Xcode Command Line Tools
(`xcode-select --install`).

```sh
make install          # builds and copies Solitaire.app to ~/Applications
make install INSTALL_DIR=/Applications   # system-wide instead
```

## First run

Open **Solitaire** from `~/Applications` (or run `make run` from the source
tree). The app is ad-hoc signed, so if Gatekeeper complains the first time,
right-click it and choose **Open**.

There is nothing to configure. The window size and position, the draw mode
and the high scores are saved in the app's user defaults (`io.camb.hermit.solitaire`).
