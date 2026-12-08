#!/bin/bash
# Build libfprint with either the open-source fpca921+SIGFM driver or the
# closed-source fpcmoh+libfpcbep.so driver for FPC 10a5:a921.
#
# Usage:
#   ./build.sh [--driver open|closed|both]
#
# Default driver:
#   open   (unless STUB_BLOB=1 is set, in which case closed)
#
# Build dependencies:
#   sudo apt install -y git curl meson ninja-build gcc g++ pkg-config \
#        libglib2.0-dev libgusb-dev libnss3-dev libssl-dev libusb-1.0-0-dev \
#        libpixman-1-dev libgudev-1.0-dev libjson-glib-dev python3

set -euo pipefail

SRC="$(cd "$(dirname "$0")" && pwd)"
BUILD="$SRC/build"

OPEN_BASE_COMMIT="e7d5dff00aec813df43ed8d13dcd5b5e6ee1ca9b"
OPEN_PATCH="$SRC/patches-open/fpca921-sigfm.patch"
OPEN_TREE="$BUILD/libfprint-open-src"

CLOSED_TAG="${LIBFPRINT_TAG:-v1.94.6}"
CLOSED_TREE="$BUILD/libfprint-closed-src"
MR_URL="https://gitlab.freedesktop.org/libfprint/libfprint/-/merge_requests/396.patch"

DRIVER=""
if [ "$#" -gt 0 ]; then
  case "$1" in
    --driver)
      [ "$#" -eq 2 ] || { echo "usage: $0 [--driver open|closed|both]" >&2; exit 1; }
      DRIVER="$2"
      ;;
    open|closed|both)
      DRIVER="$1"
      ;;
    *)
      echo "usage: $0 [--driver open|closed|both]" >&2
      exit 1
      ;;
  esac
fi

if [ -z "$DRIVER" ]; then
  if [ "${STUB_BLOB:-0}" = "1" ]; then
    DRIVER="closed"
  else
    DRIVER="open"
  fi
fi

case "$DRIVER" in
  open|closed|both) ;;
  *) echo "ERROR: unknown driver '$DRIVER' (expected open, closed, or both)" >&2; exit 1 ;;
esac

[ "$(id -u)" -ne 0 ] || { echo "do NOT run this as root" >&2; exit 1; }

mkdir -p "$BUILD" "$SRC/dist"

verify_id_table() {
  local lib="$1"
  python3 - "$lib" <<'PYEOF'
import sys
data = open(sys.argv[1], 'rb').read()
entry = (0xa921).to_bytes(4, 'little') + (0x10a5).to_bytes(4, 'little')
if data.count(entry) < 1:
    sys.stderr.write("    id_table 10a5:a921: ABSENT\n")
    sys.exit(1)
print("    id_table 10a5:a921: present")
PYEOF
}

build_open() {
  echo "================================================================"
  echo "Building OPEN-SOURCE driver (fpca921 + OpenSSL 3 + pure-C SIGFM)"
  echo "================================================================"
  [ -f "$OPEN_PATCH" ] || { echo "ERROR: missing $OPEN_PATCH" >&2; exit 1; }

  if [ ! -d "$OPEN_TREE/.git" ]; then
    echo "==> fetching libfprint base commit $OPEN_BASE_COMMIT"
    git init "$OPEN_TREE"
    git -C "$OPEN_TREE" remote add origin https://gitlab.freedesktop.org/libfprint/libfprint.git
    git -C "$OPEN_TREE" fetch --depth 1 origin "$OPEN_BASE_COMMIT"
    git -C "$OPEN_TREE" checkout -b base FETCH_HEAD
  fi

  echo "==> applying patches-open/fpca921-sigfm.patch"
  git -C "$OPEN_TREE" reset --hard "$OPEN_BASE_COMMIT"
  git -C "$OPEN_TREE" clean -fd -e builddir
  git -C "$OPEN_TREE" apply --whitespace=error "$OPEN_PATCH"

  echo "==> configuring"
  rm -rf "$OPEN_TREE/builddir"
  meson setup "$OPEN_TREE/builddir" "$OPEN_TREE" \
    --prefix=/opt/fpc-a921/open \
    -Ddrivers=fpca921,virtual_image \
    -Dgtk-examples=false -Ddoc=false -Dintrospection=false

  echo "==> building"
  ninja -C "$OPEN_TREE/builddir"

  echo "==> running unit tests"
  meson test -C "$OPEN_TREE/builddir" --suite unit-tests --print-errorlogs

  mkdir -p "$SRC/dist/open"
  local out="$SRC/dist/open/libfprint-2.so.2.0.0"
  cp "$OPEN_TREE/builddir/libfprint/libfprint-2.so.2.0.0" "$out"

  echo "==> verifying $out"
  if objdump -p "$out" | awk '/NEEDED/ && /libfpcbep\.so/ {f=1} END {exit !f}'; then
    echo "ERROR: open build unexpectedly links libfpcbep.so" >&2
    exit 1
  fi
  echo "    proprietary blob    : none (pure OpenSSL 3 + SIGFM)"

  if strings -a "$out" | awk '$0 == "FPC A921 Fingerprint Sensor" {f=1} END {exit !f}'; then
    echo "    fpca921 driver      : present"
  else
    echo "    fpca921 driver      : MISSING" >&2
    exit 1
  fi

  verify_id_table "$out"
  echo
  echo "Open-source build ready: $out"
  echo "Install: sudo ./install.sh --driver open"
}

build_closed() {
  echo "================================================================"
  echo "Building CLOSED-SOURCE driver (fpcmoh + libfpcbep.so + TLS shim)"
  echo "================================================================"

  local blobdir=""
  if [ "${STUB_BLOB:-0}" = "1" ]; then
    echo "==> STUB_BLOB=1: linking against a generated stub, not the real matcher"
    blobdir="$BUILD/stub"
  elif [ -n "${BLOBDIR:-}" ]; then
    blobdir="$BLOBDIR"
  elif [ -f "$SRC/blob/libfpcbep.so" ]; then
    blobdir="$SRC/blob"
  elif [ -f /opt/fpc-a921/lib/libfpcbep.so ]; then
    blobdir=/opt/fpc-a921/lib
  else
    cat >&2 <<'EOF'
ERROR: libfpcbep.so not found.

  Fetch it first with:
      ./get-blob.sh
  Or build the open-source driver instead:
      ./build.sh --driver open
EOF
    exit 1
  fi

  if [ ! -d "$CLOSED_TREE/.git" ]; then
    echo "==> cloning libfprint $CLOSED_TAG"
    git clone --depth 1 --branch "$CLOSED_TAG" \
      https://gitlab.freedesktop.org/libfprint/libfprint.git "$CLOSED_TREE"
  fi

  if [ ! -f "$BUILD/mr396.patch" ]; then
    echo "==> fetching merge request 396 (the fpcmoh driver)"
    curl -fsSL --retry 3 -o "$BUILD/mr396.patch" "$MR_URL"
  fi

  echo "==> applying merge request 396 + patches/"
  git -C "$CLOSED_TREE" checkout -- .
  rm -rf "$CLOSED_TREE/libfprint/drivers/fpcmoh"
  git -C "$CLOSED_TREE" apply "$BUILD/mr396.patch"
  for p in "$SRC"/patches/*.patch; do
    [ -e "$p" ] || continue
    echo "    $(basename "$p")"
    git -C "$CLOSED_TREE" apply "$p"
  done

  if [ "${STUB_BLOB:-0}" = "1" ]; then
    mkdir -p "$blobdir"
    echo 'static int stub_placeholder;' > "$BUILD/stub.c"
    cc -shared -fPIC -o "$blobdir/libfpcbep.so" "$BUILD/stub.c"
  fi

  local linkargs="-L$blobdir -Wl,-rpath-link,$blobdir"
  echo "==> configuring"
  rm -rf "$CLOSED_TREE/builddir"
  meson setup "$CLOSED_TREE/builddir" "$CLOSED_TREE" \
    --prefix=/opt/fpc-a921 \
    -Ddrivers=fpcmoh \
    -Dgtk-examples=false -Ddoc=false -Dintrospection=false \
    -Dc_link_args="$linkargs" -Dcpp_link_args="$linkargs"

  if [ "${STUB_BLOB:-0}" = "1" ]; then
    echo "==> discovering matcher symbols"
    ninja -C "$CLOSED_TREE/builddir" > "$BUILD/first-pass.log" 2>&1 || true
    local obj
    obj="$(find "$CLOSED_TREE/builddir" -name '*fpcmoh_fpc.c.o' -print -quit)"
    [ -n "$obj" ] || { echo "ERROR: driver object not built" >&2; exit 1; }
    nm -u "$obj" | awk '$NF ~ /^(fpc_|mbedtls_)/ {print $NF}' | sort -u > "$BUILD/stub-syms.txt"
    {
      echo '/* Generated by build.sh (STUB_BLOB=1). Satisfies the linker only. */'
      while read -r s; do
        [ -n "$s" ] && echo "long $s (void) { return -1; }"
      done < "$BUILD/stub-syms.txt"
    } > "$BUILD/stub.c"
    cc -shared -fPIC -o "$blobdir/libfpcbep.so" "$BUILD/stub.c"
  fi

  echo "==> building"
  ninja -C "$CLOSED_TREE/builddir"

  mkdir -p "$SRC/dist/closed"
  local out="$SRC/dist/closed/libfprint-2.so.2.0.0"
  local shim="$SRC/dist/closed/libfpc_tlsclient.so"
  cp "$CLOSED_TREE/builddir/libfprint/libfprint-2.so.2.0.0" "$out"
  cc -shared -fPIC -O2 -o "$shim" "$SRC/tools/fpc_tlsclient.c" -ldl

  # Keep top-level dist/ copies for compatibility with existing checks
  cp "$out" "$SRC/dist/libfprint-2.so.2.0.0"
  cp "$shim" "$SRC/dist/libfpc_tlsclient.so"

  echo "==> verifying $out"
  objdump -p "$out" | awk '/SONAME|NEEDED.*fpcbep/ {print "    "$0}'
  if strings -a "$out" | awk '$0 == "FPC MOH Fingerprint Sensor" {f=1} END {exit !f}'; then
    echo "    fpcmoh driver       : present"
  else
    echo "    fpcmoh driver       : MISSING" >&2
    exit 1
  fi
  verify_id_table "$out"
  echo
  echo "Closed-source build ready: $out"
  echo "Install: sudo ./install.sh --driver closed"
}

case "$DRIVER" in
  open)
    build_open
    ;;
  closed)
    build_closed
    ;;
  both)
    build_open
    echo
    build_closed
    ;;
esac
