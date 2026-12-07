#!/bin/bash
# Switch fprintd between installed open-source (fpca921+SIGFM) and
# closed-source (fpcmoh+libfpcbep.so) drivers without rebuilding.
#
# Usage:
#   ./switch.sh status
#   sudo ./switch.sh open|closed

set -euo pipefail

UDEV=/etc/udev/rules.d/60-libfprint-2-device-fpc-a921.rules
DROPIN_DIR=/etc/systemd/system/fprintd.service.d
DROPIN="$DROPIN_DIR/90-fpc-a921-local.conf"

OPEN_PREFIX=/opt/fpc-a921/open/lib
CLOSED_PREFIX=/opt/fpc-a921/lib

CMD="${1:-status}"

show_status() {
  local active="distro"
  if [ -f "$DROPIN" ]; then
    if grep -q "$OPEN_PREFIX" "$DROPIN"; then
      active="open (fpca921 + SIGFM)"
    elif grep -q "$CLOSED_PREFIX" "$DROPIN"; then
      active="closed (fpcmoh + libfpcbep.so)"
    else
      active="custom ($DROPIN)"
    fi
  fi

  local open_installed="no"
  local closed_installed="no"
  [ -f "$OPEN_PREFIX/libfprint-2.so.2.0.0" ] && open_installed="yes"
  if [ -f "$CLOSED_PREFIX/libfprint-2.so.2.0.0" ] &&
     [ -f "$CLOSED_PREFIX/libfpcbep.so" ] &&
     [ -f "$CLOSED_PREFIX/libfpc_tlsclient.so" ]; then
    closed_installed="yes"
  fi

  echo "Active fprintd driver : $active"
  echo "Installed open        : $open_installed ($OPEN_PREFIX)"
  echo "Installed closed      : $closed_installed ($CLOSED_PREFIX)"
}

case "$CMD" in
  status)
    show_status
    exit 0
    ;;
  open)
    [ "$(id -u)" -eq 0 ] || { echo "must run as root (sudo $0 open)" >&2; exit 1; }
    [ -f "$OPEN_PREFIX/libfprint-2.so.2.0.0" ] || {
      echo "open driver not installed in $OPEN_PREFIX; run ./build.sh --driver open && sudo ./install.sh --driver open" >&2
      exit 1
    }
    ln -sf libfprint-2.so.2.0.0 "$OPEN_PREFIX/libfprint-2.so.2"
    cat > "$UDEV" <<'EOF'
# FPC 10a5:a921 (HONOR MagicBook Pro 16) - open-source fpca921 driver in /opt/fpc-a921/open/lib.
SUBSYSTEM=="usb", ATTRS{idVendor}=="10a5", ATTRS{idProduct}=="a921", ATTRS{dev}=="*", TEST=="power/control", ATTR{power/control}="auto"
SUBSYSTEM=="usb", ATTRS{idVendor}=="10a5", ATTRS{idProduct}=="a921", ENV{LIBFPRINT_DRIVER}="FPC A921 Fingerprint Sensor"
EOF
    install -d -m 0755 "$DROPIN_DIR"
    cat > "$DROPIN" <<EOF
[Service]
Environment=LD_LIBRARY_PATH=$OPEN_PREFIX
EOF
    ;;
  closed)
    [ "$(id -u)" -eq 0 ] || { echo "must run as root (sudo $0 closed)" >&2; exit 1; }
    for f in "$CLOSED_PREFIX/libfprint-2.so.2.0.0" \
             "$CLOSED_PREFIX/libfpcbep.so" \
             "$CLOSED_PREFIX/libfpc_tlsclient.so"; do
      [ -f "$f" ] || {
        echo "missing $f; run ./get-blob.sh && ./build.sh --driver closed && sudo ./install.sh --driver closed" >&2
        exit 1
      }
    done
    ln -sf libfprint-2.so.2.0.0 "$CLOSED_PREFIX/libfprint-2.so.2"
    install -d -m 0755 /var/log/fpc
    cat > "$UDEV" <<'EOF'
# FPC 10a5:a921 (HONOR MagicBook Pro 16) - closed-source fpcmoh driver in /opt/fpc-a921/lib.
SUBSYSTEM=="usb", ATTRS{idVendor}=="10a5", ATTRS{idProduct}=="a921", ATTRS{dev}=="*", TEST=="power/control", ATTR{power/control}="auto"
SUBSYSTEM=="usb", ATTRS{idVendor}=="10a5", ATTRS{idProduct}=="a921", ENV{LIBFPRINT_DRIVER}="FPC MOH Fingerprint Sensor"
EOF
    install -d -m 0755 "$DROPIN_DIR"
    cat > "$DROPIN" <<EOF
[Service]
Environment=LD_LIBRARY_PATH=$CLOSED_PREFIX
Environment=LD_PRELOAD=$CLOSED_PREFIX/libfpc_tlsclient.so
UnsetEnvironment=FPC_DUMP_DIR FPC_DUMP_IMG FPC_TLS_TRACE FPC_IMG_DIAG FPC_IMG_FILL
ReadWritePaths=/var/log/fpc
EOF
    ;;
  *)
    echo "usage: $0 status | sudo $0 open|closed" >&2
    exit 1
    ;;
esac

udevadm control --reload-rules
udevadm trigger --subsystem-match=usb
systemctl daemon-reload
systemctl restart fprintd 2>/dev/null || true

show_status
echo "Note: /var/lib/fprint templates are stored per driver; re-enroll if switching drivers for the first time."
