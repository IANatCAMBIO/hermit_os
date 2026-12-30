#!/bin/sh
# =============================================================================
# migrate_from_cambio.sh — move one Mac's camb.io apps and data to Hermit OS
#
# Run once, with every camb.io / Hermit OS app quit, through `make migrate`
# at the repository root (which builds the helper first):
#
#   tools/migrate/migrate_from_cambio.sh <path to hermit_migrate>
#
# In order, it:
#   1. refuses to start while any of the apps is running, or without the
#      certificate Sparrow is signed with;
#   2. moves ~/Library/Application Support/camb.io to .../Hermit OS (the
#      shared database, its backups, Browser's data) and fixes a pointer
#      file that named the old folder;
#   3. copies each app's preferences from its old bundle id to the new one,
#      and the Files-as-default-file-viewer setting;
#   4. moves the per-bundle-id folders macOS keeps (WebKit cookies and site
#      data, HTTP storage, caches, saved window state);
#   5. copies Browser's card numbers to the new Keychain service;
#   6. replaces the old Claude Code skills with the new ones' names;
#   7. builds and installs every app (`make install`), moves the old
#      camb.io_db_mgr.app to the Trash, and re-points the default web
#      browser and Markdown viewer at the new ids;
#   8. renames the Apple Notes folder "Notes (camb.io)" to "Notes (Hermit OS)".
#
# Nothing old is deleted except the moved data: the old preference domains
# and Keychain items stay until you remove them (see README.md, "Migrating
# from camb.io").  Re-running it is safe: every step skips what is done.
#
# Exit status: 0 on success, 1 when a step stopped the migration.
# =============================================================================

set -eu

HELPER=${1:?usage: migrate_from_cambio.sh <path to hermit_migrate>}
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
SUPPORT="$HOME/Library/Application Support"
OLD_DIR="$SUPPORT/camb.io"
NEW_DIR="$SUPPORT/Hermit OS"

# Old and new bundle ids, one pair per line.
ID_PAIRS="com.cambio.browser io.camb.hermit.browser
com.cambio.files io.camb.hermit.files
com.cambio.markdown_preview io.camb.hermit.markdown_preview
com.cambio.notes io.camb.hermit.notes
com.cambio.tasks io.camb.hermit.tasks
com.cambio.db io.camb.hermit.db
com.local.gofish io.camb.hermit.go_fish
io.camb.solitaire io.camb.hermit.solitaire"

# die — print a message and stop.  Inputs: the message.  Output: exits 1.
die() {
    echo "migrate: $*" >&2
    exit 1
}

# move_if_new — move a file or folder unless the destination exists.
# Inputs: source path, destination path.  Output: none; reports a skip.
move_if_new() {
    if [ -e "$1" ]; then
        if [ -e "$2" ]; then
            echo "  kept both (destination exists): $2"
        else
            mv "$1" "$2"
            echo "  moved: $2"
        fi
    fi
}

echo "1. Checking that no app is running"
running=$(pgrep -fl "$HOME/Applications/(camb\.io_db_mgr|hermit_db|Notes|Tasks|Browser|Files|go_fish|Solitaire|Markdown ?Preview)\.app/Contents/MacOS/" || true)
[ -z "$running" ] || die "quit these first:
$running"
# Installing Sparrow fails without its certificate, which would end this
# halfway, in step 7.
security find-identity -v -p codesigning | grep -q '"Sparrow Dev"' \
    || die "Sparrow needs a certificate first: make -C apps/sparrow cert"

echo "2. Moving the data folder"
if [ -d "$OLD_DIR" ]; then
    # A new app run before the migration leaves an empty folder behind;
    # rmdir only succeeds when it holds nothing.
    [ ! -d "$NEW_DIR" ] || rmdir "$NEW_DIR" 2>/dev/null || true
    [ ! -e "$NEW_DIR" ] || die "both '$OLD_DIR' and '$NEW_DIR' exist; merge them by hand"
    mv "$OLD_DIR" "$NEW_DIR"
    rm -f "$NEW_DIR/camb.io_db.lock" "$NEW_DIR/camb.io_db_mgr.lock"
    echo "  moved: $NEW_DIR"
elif [ -d "$NEW_DIR" ]; then
    echo "  already moved"
else
    echo "  no camb.io data folder"
fi
if [ -f "$NEW_DIR/location" ]; then
    loc=$(cat "$NEW_DIR/location")
    case "$loc" in
    "$OLD_DIR"/*)
        printf '%s\n' "$NEW_DIR${loc#"$OLD_DIR"}" > "$NEW_DIR/location"
        echo "  pointer file now names: $(cat "$NEW_DIR/location")" ;;
    esac
fi

echo "3. Copying preferences"
echo "$ID_PAIRS" | while read -r old new; do
    if defaults read "$old" > /dev/null 2>&1; then
        if defaults read "$new" > /dev/null 2>&1; then
            echo "  kept both (already set): $new"
        else
            defaults export "$old" - | defaults import "$new" -
            echo "  copied: $old -> $new"
        fi
        if defaults export "$old" - | grep -q 'camb\.io'; then
            echo "  note: $old has values naming camb.io; check $new"
        fi
    fi
done
if [ "$(defaults read -g NSFileViewer 2> /dev/null || true)" = "com.cambio.files" ]; then
    defaults write -g NSFileViewer -string io.camb.hermit.files
    echo "  Files is still the default file viewer"
fi

echo "4. Moving per-app system folders"
echo "$ID_PAIRS" | while read -r old new; do
    move_if_new "$HOME/Library/WebKit/$old" "$HOME/Library/WebKit/$new"
    move_if_new "$HOME/Library/HTTPStorages/$old" "$HOME/Library/HTTPStorages/$new"
    move_if_new "$HOME/Library/HTTPStorages/$old.binarycookies" "$HOME/Library/HTTPStorages/$new.binarycookies"
    move_if_new "$HOME/Library/Caches/$old" "$HOME/Library/Caches/$new"
    move_if_new "$HOME/Library/Saved Application State/$old.savedState" "$HOME/Library/Saved Application State/$new.savedState"
done

echo "5. Copying Browser's cards in the Keychain (macOS may ask to allow access)"
"$HELPER" keychain || die "the Keychain copy failed; nothing old was removed"

echo "6. Replacing the old Claude Code skills"
[ ! -L "$HOME/.claude/skills/cambio_data" ] || rm "$HOME/.claude/skills/cambio_data"
if [ -d "$HOME/.claude/skills/cambio-browser" ]; then
    rm -f "$HOME/.claude/skills/cambio-browser/SKILL.md"
    rmdir "$HOME/.claude/skills/cambio-browser" 2> /dev/null || echo "  kept ~/.claude/skills/cambio-browser: it holds more than SKILL.md"
fi

echo "7. Installing the Hermit OS apps"
make -C "$ROOT" install
if [ -d "$HOME/Applications/camb.io_db_mgr.app" ]; then
    mv "$HOME/Applications/camb.io_db_mgr.app" "$HOME/.Trash/camb.io_db_mgr.app.$(date +%s)"
    echo "  moved the old camb.io_db_mgr.app to the Trash"
fi
"$HELPER" handlers || echo "  some defaults could not be changed; set them in System Settings"

echo "8. Renaming the Apple Notes folder (macOS may ask to allow Notes automation)"
osascript -e 'tell application "Notes"
    if (exists folder "Notes (camb.io)") and not (exists folder "Notes (Hermit OS)") then
        set name of folder "Notes (camb.io)" to "Notes (Hermit OS)"
        return "  renamed"
    end if
    return "  nothing to rename"
end tell' || echo "  could not rename it; rename \"Notes (camb.io)\" in Apple Notes by hand"

cat <<'EOF'

Done.  By hand:
  - Open Hermit OS Database Manager and turn on "Start at login"; remove the
    old camb.io_db entry in System Settings > General > Login Items (and the
    old Files entry, if Files starts at login).
  - Grant again any privacy permission an app asks for (macOS ties them to
    the bundle id).
  - Open each app once and check it; then remove the old preferences and
    Keychain items (README.md, "Migrating from camb.io").
EOF
