#!/bin/sh
# one_folder.sh — bring an app's own files into the Hermit OS folder, where
# the app now looks for them.  Run by `make install` in apps/notes and
# apps/tasks, once the running copy has stopped; there is nothing to do
# after the first time.
#
# Moves, within ~/Library/Application Support:
#   Notes: Notes/notes.ini, Notes/apple_notes.db*  to  Hermit OS/notes/
#   Tasks: Tasks/tasks.ini                         to  Hermit OS/tasks/
# Nothing is overwritten or deleted; what else is in the old folder (old
# databases, backups) stays there.
#
# Usage: one_folder.sh Notes|Tasks [<Application Support folder>]
# Exit status: 0 when done or nothing was to do, 1 when a move failed, 2 on
# bad usage.
set -eu

app=${1:-}
support=${2:-"$HOME/Library/Application Support"}
case $app in
Notes) new="$support/Hermit OS/notes"; files="notes.ini apple_notes.db apple_notes.db-wal apple_notes.db-shm" ;;
Tasks) new="$support/Hermit OS/tasks"; files="tasks.ini" ;;
*)     echo "usage: one_folder.sh Notes|Tasks [<Application Support folder>]" >&2; exit 2 ;;
esac

for name in $files; do
    old="$support/$app/$name"
    if [ ! -e "$old" ]; then
        continue
    fi
    if [ -e "$new/$name" ]; then
        echo "Left alone: $old ($new/$name is there already)"
        continue
    fi
    mkdir -p "$new"
    chmod 700 "$new"
    mv -n "$old" "$new/$name"
    echo "Moved $old to $new/"
done
