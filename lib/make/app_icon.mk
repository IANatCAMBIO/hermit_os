# =============================================================================
# app_icon.mk — the one recipe every Hermit OS app builds its icon with.
#
# An app keeps its icon as one 1024x1024 PNG with a transparent background,
# resources/app_icon.png. This fragment turns it into build/app_icon.icns:
# sips renders every size an iconset holds and iconutil packs them. Both
# ship with macOS. The bundle rule copies $(ICON) into Contents/Resources
# and sets CFBundleIconFile to app_icon. An app with a second icon (Vault's
# key files) gets build/<name>.icns from resources/<name>.png the same way,
# by depending on it.
#
# Use, after the app's `all` target (so `all` stays the default goal):
#
#   HERMIT_ROOT ?= $(abspath $(CURDIR)/../..)
#   include $(HERMIT_ROOT)/lib/make/app_icon.mk
#
# Inputs (set before the include to override):
#   ICON_SRC — the 1024 px PNG             (default resources/app_icon.png)
# Outputs:
#   ICON     — the packed icon             (build/app_icon.icns)
# Requires:
#   a `build` target that creates build/ (an order-only prerequisite here)
# =============================================================================

ICON_SRC ?= resources/app_icon.png
ICON      = build/app_icon.icns

# sips now and then cannot rename its temporary file into the iconset
# directory ("Error 13: an unknown error occurred"), which left the iconset
# short of a size or two; iconutil then either failed or packed an icns
# missing them, and the error surfaced further on as a bundle that would
# not assemble. Each render is retried and its output checked, and a size
# that still will not render stops the build where it went wrong.
# The iconset is packed from build/<name>.iconset.
define pack_icon
	@rm -rf $(@:.icns=.iconset) && mkdir -p $(@:.icns=.iconset)
	@render() { \
	    for try in 1 2 3; do \
	        sips -z $$1 $$1 $< --out "$$2" >/dev/null 2>&1 && [ -s "$$2" ] && return 0; \
	        sleep 1; \
	    done; \
	    echo "$@: could not render $$2 at $$1 px" >&2; \
	    return 1; \
	}; \
	for s in 16 32 128 256 512; do \
	    render $$s $(@:.icns=.iconset)/icon_$${s}x$${s}.png || exit 1; \
	    render $$((s * 2)) $(@:.icns=.iconset)/icon_$${s}x$${s}@2x.png || exit 1; \
	done
	@iconutil -c icns -o $@ $(@:.icns=.iconset)
endef

$(ICON): $(ICON_SRC) | build
	$(pack_icon)

build/%.icns: resources/%.png | build
	$(pack_icon)
