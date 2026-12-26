# icon_draw

Draws an app's icon from a description of its shape, inked like the painted
icons of the other apps. Pomodoro's tomato and Drives' cask are made with it.

An app describes its icon in `tools/draw_icon.c`: where the surfaces are, their
colours and how much they shine. It includes
`$(HERMIT_ROOT)/lib/make/draw_icon.mk` after `app.mk`, and `make icon` then
draws the 2048 px master in `icons/` and the app's own
`resources/app_icon.png` from it. `src/icon_draw.h` documents the rest.
