#!/bin/bash
# Install the FPC 10a5:a921 fingerprint driver isolated for fprintd only.
#
# Installs libfprint built from source + libfpc_tlsclient.so + libfpcbep.so into
# /opt/fpc-a921/lib and points ONLY fprintd.service at it via a systemd drop-in.
# Nothing under /usr/lib is modified, moved, or overwritten.
#
# Build first with ./build.sh, then: sudo ./install.sh

set -euo pipefail

PREFIX=/opt/fpc-a921/lib
SRC="$(cd "$(dirname "$0")" && pwd)"
LIB="$SRC/dist/libfprint-2.so.2.0.0"
SHIM="$SRC/dist/libfpc_tlsclient.so"
BLOB="${FPCBEP:-$SRC/blob/libfpcbep.so}"
UDEV=/etc/udev/rules.d/60-libfprint-2-device-fpc-a921.rules
DROPIN_DIR=/etc/systemd/system/fprintd.service.d
DROPIN="$DROPIN_DIR/90-fpc-a921-local.conf"

[ "$(id -u)" -eq 0 ] || { echo "must run as root (sudo ./install.sh)" >&2; exit 1; }

for f in "$LIB" "$SHIM" "$BLOB"; do
  [ -f "$f" ] || { echo "missing: $f" >&2
                   echo "  (run ./get-blob.sh then ./build.sh first)" >&2
                   exit 1; }
done

echo "==> verifying $LIB"

if [ "$(strings -a "$LIB" | awk '$0 == "FPC MOH Fingerprint Sensor" {c++} END {print c+0}')" -eq 0 ]; then
  echo "ERROR: $LIB does not contain the fpcmoh driver." >&2
  echo "       Was it built with -Ddrivers=fpcmoh ?" >&2
  exit 1
fi

python3 - "$LIB" <<'PYEOF' || exit 1
import sys
data = open(sys.argv[1], 'rb').read()
entry = bytes.fromhex('21a90000a5100000')   # pid=0xa921, vid=0x10a5, LE
if data.count(entry) < 1:
    sys.stderr.write("ERROR: no 10a5:a921 entry found in any id_table.\n"
                     "       The a921 support patch is not applied to this build.\n")
    sys.exit(1)
print("    fpcmoh driver present, 10a5:a921 in id_table -- OK")
PYEOF

if [ "$(objdump -p "$LIB" | awk '/NEEDED/ && /libfpcbep\.so/ {c++} END {print c+0}')" -gt 0 ]; then
  echo "    libfpcbep.so is a DT_NEEDED entry -- OK"
else
  echo "    note: libfpcbep.so not in DT_NEEDED (dlopen-style build) -- continuing"
fi

echo "==> installing libfprint + TLS shim + FPC blob to $PREFIX"
install -d -m 0755 "$PREFIX"
install -m 0644 "$LIB"  "$PREFIX/libfprint-2.so.2.0.0"
install -m 0644 "$BLOB" "$PREFIX/libfpcbep.so"
install -m 0644 "$SHIM" "$PREFIX/libfpc_tlsclient.so"
ln -sf libfprint-2.so.2.0.0 "$PREFIX/libfprint-2.so.2"

echo "==> creating /var/log/fpc"
install -d -m 0755 /var/log/fpc

echo "==> installing udev rule -> $UDEV"
cat > "$UDEV" <<'EOF'
# FPC 10a5:a921 (HONOR MagicBook Pro 16) - handled by the fpcmoh driver in /opt/fpc-a921/lib.
SUBSYSTEM=="usb", ATTRS{idVendor}=="10a5", ATTRS{idProduct}=="a921", ATTRS{dev}=="*", TEST=="power/control", ATTR{power/control}="auto"
SUBSYSTEM=="usb", ATTRS{idVendor}=="10a5", ATTRS{idProduct}=="a921", ENV{LIBFPRINT_DRIVER}="FPC MOH Fingerprint Sensor"
EOF

echo "==> installing systemd drop-in -> $DROPIN"
install -d -m 0755 "$DROPIN_DIR"
cat > "$DROPIN" <<EOF
[Service]
Environment=LD_LIBRARY_PATH=$PREFIX
Environment=LD_PRELOAD=$PREFIX/libfpc_tlsclient.so
UnsetEnvironment=FPC_DUMP_DIR FPC_DUMP_IMG FPC_TLS_TRACE FPC_IMG_DIAG FPC_IMG_FILL
ReadWritePaths=/var/log/fpc
EOF

echo "==> reloading udev + systemd"
udevadm control --reload-rules
udevadm trigger --subsystem-match=usb
systemctl daemon-reload
systemctl restart fprintd 2>/dev/null || true

echo
echo "FINISHED. Enroll and verify in a desktop terminal:"
echo "  fprintd-enroll -f right-index-finger"
echo "  fprintd-verify -f right-index-finger"
echo "To remove: sudo ./uninstall.sh"
