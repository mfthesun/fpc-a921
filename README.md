# FPC `10a5:a921` Fingerprint Driver for Linux (HONOR MagicBook Pro 16 2024 DRA-XX)

This repository provides **two isolated `libfprint` drivers** for the **FPC `10a5:a921`** USB fingerprint sensor (`024.26.0.39` firmware) on the HONOR MagicBook Pro 16 2024 (DRA-XX), without modifying `/usr/lib`:

| Driver | Flag | Proprietary Blob | Matcher | Enroll Stages | Goal |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Open-Source `fpca921`** | `--driver open` (default) | **None** (pure OpenSSL 3) | Built-in pure-C **SIGFM** | 10 (with placement & duplicate checks) | Upstream `libfprint` ([Issue #933](https://gitlab.freedesktop.org/libfprint/libfprint/-/work_items/933)) |
| **Closed-Source `fpcmoh`** | `--driver closed` | `libfpcbep.so` + `libfpc_tlsclient.so` shim | FPC Enclave (`libfpcbep.so`) | FPC matcher-driven | Proven fallback |

---

## Build Dependencies (Ubuntu / Debian)

```bash
sudo apt install -y git curl meson ninja-build gcc g++ pkg-config \
  libglib2.0-dev libgusb-dev libnss3-dev libssl-dev libusb-1.0-0-dev \
  libpixman-1-dev libgudev-1.0-dev libjson-glib-dev python3
```

---

## Quick Start: Open-Source Driver (Recommended)

Zero proprietary blobs. Builds `fpca921` + pure-C SIGFM and runs all `libfprint` unit tests:

```bash
./build.sh --driver open
sudo ./install.sh --driver open
fprintd-enroll -f left-index-finger
fprintd-verify -f left-index-finger
```

---

## Fallback: Closed-Source `fpcmoh` Driver

Requires `libfpcbep.so` (fetched locally via `./get-blob.sh`, never committed):

```bash
./get-blob.sh
./build.sh --driver closed
sudo ./install.sh --driver closed
fprintd-enroll -f right-index-finger
```

---

## Switching Between Drivers & Uninstalling

If both drivers are installed (into `/opt/fpc-a921/open/lib` and `/opt/fpc-a921/lib`), switch at any time without rebuilding:

```bash
./switch.sh status
sudo ./switch.sh open
sudo ./switch.sh closed
```

> **Note:** Enrolled prints under `/var/lib/fprint/` are stored per driver name (`fpca921` vs `fpcmoh`), so enroll once after switching to a driver for the first time.

To remove all local overrides and return `fprintd` to the distribution `libfprint`:

```bash
sudo ./uninstall.sh
```

---

## Credits

- Based on the original `fpcmoh` + `10a5:a900`/`a921` reverse-engineering work in [`cityji/fpc-a921`](https://github.com/cityji/fpc-a921) and `libfprint` MR 396.
- Open-source `fpca921` protocol bring-up, `WAIT_RELEASE` firmware fix, and pure-C SIGFM matcher developed for HONOR MagicBook Pro 16 2024 (DRA-XX).

## Related Repositories (HONOR MagicBook Pro 16 Linux)

- **Main support hub (WMI, keyboard backlight, upstream patches)**: [`mfthesun/honor-magicbook-pro-16-linux`](https://github.com/mfthesun/honor-magicbook-pro-16-linux)
- **Audio (6-speaker DSP & EasyEffects)**: [`mfthesun/magicbook-linux-audio`](https://github.com/mfthesun/magicbook-linux-audio)
- **Keyboard layouts**: [`mfthesun/magicbook-keyboard-layouts`](https://github.com/mfthesun/magicbook-keyboard-layouts)
