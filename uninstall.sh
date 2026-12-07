#!/bin/bash
# Completely remove the FPC 10a5:a921 patched-libfprint installation.
#
# install.sh never modifies anything under /usr/lib, so this only removes the
# private /opt/fpc-a921 directory, systemd drop-in, udev rule, and /var/log/fpc.
# Enrolled fingerprints under /var/lib/fprint are preserved.
#
# Run: sudo ./uninstall.sh

set -euo pipefail

PREFIX=/opt/fpc-a921
UDEV=/etc/udev/rules.d/60-libfprint-2-device-fpc-a921.rules
DROPIN_DIR=/etc/systemd/system/fprintd.service.d
DROPIN="$DROPIN_DIR/90-fpc-a921-local.conf"

[ "$(id -u)" -eq 0 ] || { echo "must run as root (sudo ./uninstall.sh)" >&2; exit 1; }

echo "==> removing $DROPIN"
rm -f "$DROPIN"
rmdir "$DROPIN_DIR" 2>/dev/null || true

echo "==> removing $UDEV"
rm -f "$UDEV"

echo "==> removing $PREFIX"
rm -rf "$PREFIX"

echo "==> removing /var/log/fpc"
rm -rf /var/log/fpc

echo "==> reloading udev + systemd"
udevadm control --reload-rules
udevadm trigger --subsystem-match=usb
systemctl daemon-reload
systemctl restart fprintd 2>/dev/null || true
systemctl stop fprintd 2>/dev/null || true

echo
echo "Removed. fprintd is back on the distro libfprint:"
echo "  $(readlink -f /usr/lib/x86_64-linux-gnu/libfprint-2.so.2)"
