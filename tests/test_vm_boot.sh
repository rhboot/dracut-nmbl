#!/bin/bash

INITRAMFS=$1
TARGET_INITRAMFS=$2

# shellcheck source=tests/test_helper.sh
source tests/test_helper.sh
# shellcheck source=tests/qemu_test_lib.sh
source tests/qemu_test_lib.sh

WORKDIR="$(mktemp -d "${TMPDIR:-/tmp}/nmbl-vm-boot.XXXXXX")"
machine=""

# shellcheck disable=SC2329
cleanup() {
    if [ -n "$machine" ]; then
        qemu_test_quit "$machine" >/dev/null 2>&1 || true
    fi

    rm -rf "$WORKDIR"
}
trap cleanup EXIT

missing=()
for tool in lsinitrd mkfs.ext4; do
    command -v "$tool" >/dev/null 2>&1 || missing+=("$tool")
done

INITIAL_KVER="${KVER:-$(uname -r)}"
TARGET_KERNEL=""
TARGET_KVER=""

while IFS= read -r kernel; do
    [ -r "$kernel" ] || continue

    kver="${kernel##*/vmlinuz-}"
    case "$kver" in
        0-rescue-*) continue ;;
    esac

    [ "$kver" = "$INITIAL_KVER" ] && continue

    TARGET_KERNEL="$kernel"
    TARGET_KVER="$kver"
    break
done < <(find /boot -maxdepth 1 -type f -name 'vmlinuz-*' -print 2>/dev/null | sort -Vr)

if [ -z "$TARGET_KERNEL" ]; then
    TARGET_KERNEL="/boot/vmlinuz-$INITIAL_KVER"
    TARGET_KVER="$INITIAL_KVER"
fi

if [ ! -r "/boot/vmlinuz-$INITIAL_KVER" ]; then
    missing+=("/boot/vmlinuz-$INITIAL_KVER")
fi

if [ ! -r "$TARGET_KERNEL" ]; then
    missing+=("$TARGET_KERNEL")
fi

if [ -z "$INITRAMFS" ] || [ ! -f "$INITRAMFS" ]; then
    missing+=("initramfs")
fi

if [ -z "$TARGET_INITRAMFS" ] || [ ! -f "$TARGET_INITRAMFS" ]; then
    missing+=("target initramfs")
fi

if [ "${#missing[@]}" -gt 0 ]; then
    skip_test "boot a VM with the dracut-nmbl initramfs" "missing ${missing[*]}"
    exit 0
fi

listing="$(lsinitrd "$INITRAMFS" 2>/dev/null)"

assert_contains "usr/bin/grub2-emu" "$listing" \
    "the initramfs contains grub2-emu"
assert_contains \
    "var/lib/dracut/hooks/pre-mount/01-grub2-mount-boot.sh" \
    "$listing" \
    "the initramfs contains the pre-mount boot hook"
assert_contains \
    "usr/lib/systemd/system/grub2-emu-kexec.service" \
    "$listing" \
    "the initramfs contains grub2-emu-kexec.service"

TARGET_OPTIONS="console=tty0 loglevel=7 ignore_loglevel nomodeset"

BOOTDIR="$WORKDIR/bootdir"
BOOT_IMAGE="$WORKDIR/boot.img"
mkdir -p "$BOOTDIR/grub2"
cp "$TARGET_KERNEL" "$BOOTDIR/vmlinuz-$TARGET_KVER"
cp "$TARGET_INITRAMFS" "$BOOTDIR/target-initramfs.img"

cat > "$BOOTDIR/grub2/grub.cfg" <<EOF
set default=0
set timeout=1
set timeout_style=menu

menuentry 'dracut-nmbl test target' --id nmbl-test {
    linux /boot/vmlinuz-$TARGET_KVER $TARGET_OPTIONS
    initrd /boot/target-initramfs.img
}
EOF

NEED_MB="$(du -sm "$BOOTDIR" | cut -f1)"
SIZE_MB=$((NEED_MB + 64))
[ "$SIZE_MB" -lt 128 ] && SIZE_MB=128

truncate -s "${SIZE_MB}M" "$BOOT_IMAGE"
if ! mkfs.ext4 -q -F -L nmbl-test -d "$BOOTDIR" "$BOOT_IMAGE"; then
    fail "the /boot disk is prepared for the kexec target"
    exit 1
fi

pass "the /boot disk is prepared with kernel $TARGET_KVER"

INITIAL_CMDLINE="console=tty0 loglevel=7 ignore_loglevel nomodeset"
INITIAL_CMDLINE+=" rd.neednet=0 rd.shell=0 boot=/dev/vda"

qemu_args=(
    -m 2048
    -machine q35
    -smp 2
    -display none
    -no-reboot
    -drive "file=$BOOT_IMAGE,if=virtio,format=raw,cache=unsafe"
    -kernel "/boot/vmlinuz-$INITIAL_KVER"
    -initrd "$INITRAMFS"
    -append "$INITIAL_CMDLINE"
    -device virtio-rng-pci
    -nic none
    -serial none
)

if [ -w /dev/kvm ]; then
    qemu_args+=(-accel kvm -cpu host)
else
    qemu_args+=(-accel "tcg,thread=multi" -cpu max)
fi

machine="$(qemu_test_launch "${qemu_args[@]}")" || {
    fail "QEMU starts with the dracut-nmbl initramfs"
    exit 1
}

pass "QEMU starts with the dracut-nmbl initramfs"

if ! qemu_test_wait_for "$machine" "ARGET[O0]K" 3 300; then
    fail "the VM kexecs into the target initramfs"
    qemu_test_dump_screen "$machine"
    exit 1
fi

pass "the VM kexecs into the target initramfs"

qemu_test_quit "$machine" >/dev/null 2>&1 || true
machine=""
