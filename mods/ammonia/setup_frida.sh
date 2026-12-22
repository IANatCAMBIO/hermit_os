#!/bin/sh
#
# setup_frida.sh — download frida-gum for the three architectures and make
# libfrida-gum-x86_64-arm64e-arm64.a and fridagum.dylib from it.
#
# This code runs inside launchd, so each archive must have the checksum
# written here. curl's -k is for networks that inspect TLS: the checksum, not
# the connection, vouches for the file. For another FRIDA_VERSION, check the
# new archives and write their checksums down.
#
# Usage: sh setup_frida.sh
#
set -eu

FRIDA_VERSION=16.2.1
FAT=libfrida-gum-x86_64-arm64e-arm64.a

cd "$(dirname "$0")"
OUT=$(pwd)
TEMP=$(mktemp -d)
trap 'rm -rf "$TEMP"' EXIT

# fetch — download one architecture's archive, check it and unpack its library.
#
# Inputs:
#   $1 — the architecture, as in the archive's name
#   $2 — the archive's SHA-256
#
# Output: $TEMP/libfrida-gum-$1.a; the script ends on any failure.
fetch()
{
    echo "downloading frida-gum for $1..."
    curl -kfL --output "$TEMP/$1.tar.xz" \
        "https://github.com/frida/frida/releases/download/$FRIDA_VERSION/frida-gum-devkit-$FRIDA_VERSION-macos-$1.tar.xz"
    if ! echo "$2  $TEMP/$1.tar.xz" | shasum -a 256 -c - >/dev/null; then
        echo "error: the archive for $1 is not the one this script knows; nothing was built" >&2
        exit 1
    fi
    tar xf "$TEMP/$1.tar.xz" -C "$TEMP" libfrida-gum.a
    mv "$TEMP/libfrida-gum.a" "$TEMP/libfrida-gum-$1.a"
}

fetch x86_64 c92b45b8a9f2f8f10fabf3dfdbe4f76d0b4e610b935b7f424bf8a58b68bcc83a
fetch arm64e b3631d408d7c2480c05dca537ae07661ae47ba3babcb2816a18732546c337e57
fetch arm64 c1a42c75ec3151b64233947053e7416b1c363ca09ca578603e9e2b31018fc3c5

lipo -create "$TEMP/libfrida-gum-x86_64.a" "$TEMP/libfrida-gum-arm64e.a" "$TEMP/libfrida-gum-arm64.a" \
    -output "$TEMP/$FAT"
clang -arch x86_64 -arch arm64e -arch arm64 -lresolv -fpic -shared -Wl,-all_load "$TEMP/$FAT" \
    -o "$TEMP/fridagum.dylib"
mv "$TEMP/$FAT" "$TEMP/fridagum.dylib" "$OUT/"
echo "made $FAT and fridagum.dylib"
