#!/bin/sh

# SPDX-License-Identifier: GPL-2.0-or-later
# SPDX-FileCopyrightText: 2026 linic <linic@hotmail.ca>

##################################################################
# Runs INSIDE Tiny Core, in QEMU, as root, at the end of the boot.
# tests/qemu/run.sh puts it at /opt/bootlocal.sh with an initramfs
# overlay (Linux unpacks every cpio
# archive in the initrd, later files replace earlier ones).
#
# It mounts the test disk (/dev/sda), runs its run.sh with the output
# in output.txt on that disk, unmounts it and powers off, which ends
# QEMU. The host then reads output.txt from the disk image (debugfs).
##################################################################

DISK=/dev/sda
MOUNT_POINT=/mnt/sda

waited=0
while [ ! -b "$DISK" ] && [ "$waited" -lt 15 ]; do
  sleep 1
  waited=$((waited + 1))
done
[ -b "$DISK" ] || exit 0
mkdir -p "$MOUNT_POINT"
mount "$DISK" "$MOUNT_POINT" || exit 0
[ -x "$MOUNT_POINT/run.sh" ] || exit 0

cd "$MOUNT_POINT" || exit 0
./run.sh > output.txt 2>&1
echo "exit status: $?" >> output.txt
# The serial console (official kernel), for watching the test run.
cat output.txt > /dev/console

cd /
sync
umount "$MOUNT_POINT"
poweroff -f
