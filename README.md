# Fingerprint driver for `10a5:a921` — HONOR MagicBook Pro 16 (2024, DRA-XX)

[![build](https://github.com/mfthesun/fpc-a921/actions/workflows/ci.yml/badge.svg)](https://github.com/mfthesun/fpc-a921/actions/workflows/ci.yml)

Working `fprintd` fingerprint enrollment, verification, and GNOME lock-screen authentication on Linux for the Fingerprint Cards **`10a5:a921`** match-on-host sensor (`FPC Sensor Controller`, `64 × 176`, firmware `024.26.0.39`).

```text
$ fprintd-enroll -f right-index-finger
Enroll result: enroll-completed

$ fprintd-verify -f right-index-finger
Verify result: verify-match
```

## Verified status (HONOR MagicBook Pro 16 2024, DRA-XX, Ubuntu)

- **fprintd integration**: enrollment, `verify-match` (enrolled index finger), `verify-no-match` (middle finger), template persistence across `fprintd` restarts, GNOME lock-screen unlock, `s2idle` suspend/resume, and reboot recovery.
- **Image handling**: runs with `FPC_IMG_FILL` unset (`UnsetEnvironment=... FPC_IMG_FILL`); no synthetic mirror-padding is enabled.
- **Scope note**: `patches/0015` selects host key provisioning by hardware ID `0x0331` (shared with `a900`). Only `10a5:a921` on DRA-XX has been tested here.
- **Enrollment UX**: because the sensor is narrow (`64 × 176`), the proprietary matcher often requests ~16–22 touches (`LOW_COVERAGE` / too-similar prompts) before completing enrollment.

---

## Build and install (isolated from system `/usr/lib`)

Install build dependencies (Debian/Ubuntu):

```bash
sudo apt install -y git curl meson ninja-build gcc g++ pkg-config \
     libglib2.0-dev libgusb-dev libnss3-dev libusb-1.0-0-dev \
     libpixman-1-dev libgudev-1.0-dev libjson-glib-dev python3
```

Fetch the proprietary matcher (`libfpcbep.so`, not shipped in this repository), build `libfprint` (`v1.94.6` + MR 396 + `patches/0001..0022`) and the TLS client shim (`tools/fpc_tlsclient.c`), and install only for `fprintd.service`:

```bash
./get-blob.sh
./build.sh
sudo ./install.sh
```

Then enroll and verify in a desktop terminal:

```bash
fprintd-enroll -f right-index-finger
fprintd-verify -f right-index-finger
```

To remove completely and restore the distro `libfprint`:

```bash
sudo ./uninstall.sh
```

---

## Architecture and what is installed

```text
/opt/fpc-a921/lib/libfprint-2.so.2.0.0     libfprint 1.94.6 + MR 396 + patches/0001..0022
/opt/fpc-a921/lib/libfpc_tlsclient.so      OpenSSL TLS 1.2 PSK client shim (LD_PRELOAD)
/opt/fpc-a921/lib/libfpcbep.so             FPC proprietary matcher (fetched, not shipped)
/etc/systemd/system/fprintd.service.d/90-fpc-a921-local.conf
/etc/udev/rules.d/60-libfprint-2-device-fpc-a921.rules
/var/log/fpc/
```

### Proprietary matcher notice

This driver uses FPC's closed-source `libfpcbep.so` host matcher (downloaded from Lenovo's public driver package by `./get-blob.sh` and verified by SHA-256). Because it relies on a proprietary blob and `LD_PRELOAD` TLS shim, this repository is **not** intended for upstream `libfprint` submission.

### Patch stack summary (`patches/0001..0022`)

- `0001..0010`: `10a5:a900` baseline fixes (SSM error handling, image drain, message layout, matcher quality loop).
- `0011..0021`: `10a5:a921` support (USB ID, little-endian framing, host key provisioning + readback check, `libfpc_tlsclient.so` TLS 1.2 PSK client shim, trailing-record drain, `64 × 176` image relayout).
- `0022`: DRA-XX bring-up fix — validate `FINGER_DWN` / `FINGER_UP` / TLS keepalive events before requesting an image, tolerate delayed finger notifications during image reads, and propagate negative `fpc_identify()` errors.

---

## Credits

- Upstream [`libfprint` MR 396](https://gitlab.freedesktop.org/libfprint/libfprint/-/merge_requests/396) (`drivers/fpcmoh`)
- [`cityji/honor-magickbookpro-fingerprint-driver`](https://github.com/cityji/honor-magickbookpro-fingerprint-driver) (`10a5:a900` baseline)
- [`zoziha/fpc-a921-linux`](https://github.com/zoziha/fpc-a921-linux) (`10a5:a921` host key provisioning and TLS client shim)
- [`ArcticLampyrid/fpcmoh-10a5-a921-protocol`](https://github.com/ArcticLampyrid/fpcmoh-10a5-a921-protocol) (protocol observations)
