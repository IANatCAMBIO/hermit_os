# draw_icon.mk — `make icon`, for an app whose icon is drawn by a program: the
# app's tools/draw_icon.c, which describes it to lib/icon_draw.  Draws the
# master in icons/ (named for the app's folder), and the app's own from it.
# Include it after app.mk.

ICON_DRAW   = $(HERMIT_ROOT)/lib/icon_draw/src
MASTER_ICON = $(HERMIT_ROOT)/icons/$(notdir $(CURDIR)).png

.PHONY: icon
icon: build/draw_icon
	build/draw_icon 2048 $(MASTER_ICON)
	sips -z 1024 1024 $(MASTER_ICON) --out resources/app_icon.png >/dev/null
	@$(MAKE) -C $(HERMIT_ROOT)/icons

build/draw_icon: tools/draw_icon.c $(ICON_DRAW)/icon_draw.c $(ICON_DRAW)/icon_draw.h $(MAKEFILES_USED) | build
	$(CC) $(CFLAGS) -O3 -ffast-math -I $(ICON_DRAW) $(LDFLAGS) -o $@ $(filter %.c,$^) -framework ApplicationServices
