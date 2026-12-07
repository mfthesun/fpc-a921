#!/bin/bash
# Install either the open-source (fpca921+SIGFM) or closed-source (fpcmoh+blob)
# 10a5:a921 driver in isolation for fprintd only.
#
# Usage:
#   sudo ./install.sh [--driver open|closed]

set -euo pipefail

SRC="$(cd "$(dirname "$0")" && pwd)"
UDEV=/etc/udev/rules.d/60-libfprint-2-device-fpc-a921.rules
DROPIN_DIR=/etc/systemd/system/fprintd.service.d
DROPIN="$DROPIN_DIR/90-fpc-a921-local.conf"

DRIVER="open"
if [ "$#" -gt 0 ]; then
  case "$1" in
    --driver)
      [ "$#" -eq 2 ] || { echo "usage: sudo $0 [--driver open|closed]" >&2; exit 1; }
      DRIVER="$2"
      ;;
    open|closed)
      DRIVER="$1"
      ;;
    *)
      echo "usage: sudo $0 [--driver open|closed]" >&2
      exit 1
      ;;
  esac
fi

case "$DRIVER" in
  open|closed) ;;
  *) echo "ERROR: unknown driver '$DRIVER' (expected open or closed)" >&2; exit 1 ;;
esac

[ "$(id -u)" -eq 0 ] || { echo "must run as root (sudo $0 --driver $DRIVER)" >&2; exit 1; }

verify_a921_id() {
  local lib="$1"
  python3 - "$lib" <<'PYEOF' || exit 1
import sys
data = open(sys.argv[1], 'rb').read()
entry = bytes.fromhex('21a90000a5100000')
if data.count(entry) < 1:
    sys.stderr.write("ERROR: no 10a5:a921 entry found in id_table.\n")
    sys.exit(1)
PYEOF
}

if [ "$DRIVER" = "open" ]; then
  PREFIX=/opt/fpc-a921/open/lib
  LIB="$SRC/dist/open/libfprint-2.so.2.0.0"

  [ -f "$LIB" ] || { echo "missing: $LIB (run ./build.sh --driver open first)" >&2; exit 1; }

  if [ "$(strings -a "$LIB" | awk '$0 == "FPC A921 Fingerprint Sensor" {c++} END {print c+0}')" -eq 0 ]; then
    echo "ERROR: $LIB does not contain the fpca921 driver." >&2
    exit 1
  fi
  if objdump -p "$LIB" | awk '/NEEDED/ && /libfpcbep\.so/ {f=1} END {exit !f}'; then
    echo "ERROR: $LIB unexpectedly links libfpcbep.so." >&2
    exit 1
  fi
  verify_a921_id "$LIB"

  echo "==> installing open-source fpca921 to $PREFIX"
  install -d -m 0755 "$PREFIX"
  install -m 0644 "$LIB" "$PREFIX/libfprint-2.so.2.0.0"
  ln -sf libfprint-2.so.2.0.0 "$PREFIX/libfprint-2.so.2"

  echo "==> installing udev rule -> $UDEV"
  cat > "$UDEV" <<'EOF'
# FPC 10a5:a921 (HONOR MagicBook Pro 16) - open-source fpca921 driver in /opt/fpc-a921/open/lib.
SUBSYSTEM=="usb", ATTRS{idVendor}=="10a5", ATTRS{idProduct}=="a921", ATTRS{dev}=="*", TEST=="power/control", ATTR{power/control}="auto"
SUBSYSTEM=="usb", ATTRS{idVendor}=="10a5", ATTRS{idProduct}=="a921", ENV{LIBFPRINT_DRIVER}="FPC A921 Fingerprint Sensor"
EOF

  echo "==> installing systemd drop-in -> $DROPIN"
  install -d -m 0755 "$DROPIN_DIR"
  cat > "$DROPIN" <<EOF
[Service]
Environment=LD_LIBRARY_PATH=$PREFIX
EOF
else
  PREFIX=/opt/fpc-a921/lib
  LIB="$SRC/dist/closed/libfprint-2.so.2.0.0"
  [ -f "$LIB" ] || LIB="$SRC/dist/libfprint-2.so.2.0.0"
  SHIM="$SRC/dist/closed/libfpc_tlsclient.so"
  [ -f "$SHIM" ] || SHIM="$SRC/dist/libfpc_tlsclient.so"
  BLOB="${FPCBEP:-$SRC/blob/libfpcbep.so}"

  for f in "$LIB" "$SHIM" "$BLOB"; do
    [ -f "$f" ] || { echo "missing: $f (run ./get-blob.sh then ./build.sh --driver closed first)" >&2; exit 1; }
  done

  if [ "$(strings -a "$LIB" | awk '$0 == "FPC MOH Fingerprint Sensor" {c++} END {print c+0}')" -eq 0 ]; then
    echo "ERROR: $LIB does not contain the fpcmoh driver." >&2
    exit 1
  fi
  verify_a921_id "$LIB"

  echo "==> installing closed-source fpcmoh + TLS shim + FPC blob to $PREFIX"
  install -d -m 0755 "$PREFIX"
  install -m 0644 "$LIB" "$PREFIX/libfprint-2.so.2.0.0"
  install -m 0644 "$BLOB" "$PREFIX/libfpcbep.so"
  install -m 0644 "$SHIM" "$PREFIX/libfpc_tlsclient.so"
  ln -sf libfprint-2.so.2.0.0 "$PREFIX/libfprint-2.so.2"
  install -d -m 0755 /var/log/fpc

  echo "==> installing udev rule -> $UDEV"
  cat > "$UDEV" <<'EOF'
# FPC 10a5:a921 (HONOR MagicBook Pro 16) - closed-source fpcmoh driver in /opt/fpc-a921/lib.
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
fi

echo "==> reloading udev + systemd"
udevadm control --reload-rules
udevadm trigger --subsystem-match=usb
systemctl daemon-reload
systemctl restart fprintd 2>/dev/null || true

echo
echo "FINISHED ($DRIVER driver active)."
echo "Enroll and verify:"
echo "  fprintd-enroll -f left-index-finger"
echo "  fprintd-verify -f left-index-finger"
echo "Switch anytime (if both are installed): sudo ./switch.sh open|closed|status"
echo "Remove all: sudo ./uninstall.sh"
