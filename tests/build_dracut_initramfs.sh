#!/bin/bash

set -u

if [ "$#" -ne 1 ]; then
    echo "usage: ${0##*/} <output.img>" >&2
    exit 2
fi

OUTPUT="$1"

missing=()
for tool in make dracut grub2-emu; do
    command -v "$tool" >/dev/null 2>&1 || missing+=("$tool")
done

if [ "${#missing[@]}" -gt 0 ]; then
    echo "${0##*/}: missing required tools: ${missing[*]}" >&2
    exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOP_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

BUILD_DIR="$(mktemp -d "${TMPDIR:-/tmp}/nmbl-dracut.XXXXXX")"
trap 'rm -rf "$BUILD_DIR"' EXIT

INSTALL_DIR="$BUILD_DIR/install"
if ! make -C "$TOP_DIR" install DESTDIR="$INSTALL_DIR" >"$BUILD_DIR/install.log" 2>&1; then
    echo "${0##*/}: make install failed" >&2
    tail -n 40 "$BUILD_DIR/install.log" 2>/dev/null >&2
    exit 1
fi

if [ ! -d "$INSTALL_DIR/usr/lib/dracut/modules.d/99grub2-emu-kexec" ]; then
    echo "${0##*/}: install did not create 99grub2-emu-kexec" >&2
    exit 1
fi

BASE="$BUILD_DIR/basedir"
CONFDIR="$BUILD_DIR/conf"
mkdir -p "$BASE/modules.d" "$CONFDIR"

for entry in /usr/lib/dracut/*; do
    name="${entry##*/}"
    if [ "$name" != "modules.d" ]; then
        ln -s "$entry" "$BASE/$name"
    fi
done

for entry in /usr/lib/dracut/modules.d/*; do
    ln -s "$entry" "$BASE/modules.d/${entry##*/}"
done

ln -sfn "$INSTALL_DIR/usr/lib/dracut/modules.d/99grub2-emu-kexec" \
    "$BASE/modules.d/99grub2-emu-kexec"

GRUB2_EMU_BIN="$(command -v grub2-emu)"
KVER="${KVER:-$(uname -r)}"

mkdir -p "$(dirname "$OUTPUT")"
LOG="$(dirname "$OUTPUT")/dracut-nmbl-build.log"

if ! PATH="$(dirname "$GRUB2_EMU_BIN"):$PATH" \
    dracutbasedir="$BASE" dracut \
        --no-hostonly \
        --force \
        --confdir "$CONFDIR" \
        --add "systemd-initrd" \
        --force-add "grub2-emu-kexec" \
        --include "$GRUB2_EMU_BIN" /usr/bin/grub2-emu \
        --kver "$KVER" \
        "$OUTPUT" >"$LOG" 2>&1
then
    echo "${0##*/}: dracut failed" >&2
    tail -n 40 "$LOG" 2>/dev/null >&2
    exit 1
fi

if [ ! -s "$OUTPUT" ]; then
    echo "${0##*/}: dracut produced an empty initramfs: $OUTPUT" >&2
    exit 1
fi
