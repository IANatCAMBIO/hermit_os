#!/bin/sh
#
# uninstaller.sh — remove Ammonia and undo what its package changed.
#
# launchd has the loader in memory until the next restart and hands it to
# every program it starts, and macOS ends a program whose inserted library is
# missing. So the files stay until then: a cleanup job deletes them early in
# the next start, when nothing loads them any more. It does not matter how
# long the restart waits.
#
# Usage: sudo sh uninstaller.sh
#
set -eu

SUPPORT=/private/var/ammonia
DAEMON=/Library/LaunchDaemons/com.bedtime.ammonia.plist
CLEANUP=/Library/LaunchDaemons/com.bedtime.ammonia.cleanup.plist
VALIDATION=/Library/Preferences/com.apple.security.libraryvalidation
BOOT_ARG=-arm64e_preview_abi

if [ "$(id -u)" -ne 0 ]; then
    echo "error: run as root — sudo sh uninstaller.sh" >&2
    exit 1
fi

cat <<EOF
This removes Ammonia:
  - its launch daemon, so it is not loaded after the next restart
  - $SUPPORT, with every tweak and backup in it, during that restart
  - the system-wide switch that turns library validation off
  - $BOOT_ARG from the boot arguments; others stay
System Integrity Protection stays off: turn it on from Recovery with
"csrutil enable" if nothing else needs it off.
EOF
printf "remove Ammonia? [y/N] "
read -r ans
case "$ans" in
    y | Y) ;;
    *) echo "nothing was changed."; exit 0 ;;
esac

# The cleanup job comes first: from here on every step can be repeated.
cat > "$CLEANUP" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.bedtime.ammonia.cleanup</string>
    <key>ProgramArguments</key>
    <array>
        <string>/bin/sh</string>
        <string>-c</string>
        <string>rm -rf $SUPPORT /usr/local/bin/ammonia; rm -f $CLEANUP</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
</dict>
</plist>
EOF
chown root:wheel "$CLEANUP"
chmod 644 "$CLEANUP"

launchctl bootout system/com.bedtime.ammonia 2>/dev/null || true
rm -f "$DAEMON"
defaults delete "$VALIDATION" DisableLibraryValidation 2>/dev/null || true

args=$(nvram boot-args 2>/dev/null | cut -f 2- || true)
kept=
for arg in $args; do
    [ "$arg" = "$BOOT_ARG" ] || kept="${kept:+$kept }$arg"
done
if [ -n "$kept" ]; then
    nvram boot-args="$kept"
elif [ -n "$args" ]; then
    nvram -d boot-args
fi

echo "Ammonia is gone after the next restart. Save your work first."
printf "restart now? [y/N] "
read -r ans
case "$ans" in
    y | Y) shutdown -r now ;;
    *) echo "not restarting — run 'sudo shutdown -r now' when ready." ;;
esac
