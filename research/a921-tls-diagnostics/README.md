# Stage 1: offline a921 TLS diagnostics

Research patch against the **final reconstructed T04 source**, including its
0100/0101 patches and both original a921 probes. See `BASE.json` for the exact
input/output SHA256. This is not a patch for vanilla MR396, the default a900
build, or an installed libfprint.

## Behavior

- GET_TLS_KEY still requests 121 bytes using the existing command parameters.
  A successful short transfer is passed to the callback rather than rejected by
  the transfer layer. No request for 119 bytes, SET, FLUSH or new USB command is
  introduced.
- Discard stale key data before reading and on any failed/invalid reply. Reject
  a missing buffer, fewer than 28 bytes (the common seven-u32 envelope header),
  or a length beyond the requested buffer. Allocate/copy only `actual_length`
  and pass exactly that length to the matcher. No 1000-byte uninitialized tail.
- Start with an absent key container. `FPC_A921_SKIP_0B` leaves it absent instead
  of fabricating a zero key, and TLS setup rejects absent input before calling
  the matcher.
- A nonzero TLS setup result fails init without advancing to handshake 0x05.
  Release successfully allocated FIFO buffers on a host-connect failure.
- INIT/hello parser errors return after failing the state machine; they no
  longer advance a failed (potentially already freed) state machine.

The 28-byte check validates transport size only. It does not establish valid
header offsets, MAC, AAD, padding, crypto compatibility, or sensor firmware.
Accepting 119 bytes here is a diagnostic behavior, not proof of a valid key.
Stage 2 must resolve the Huawei/Lenovo wrapper mismatch identified by T05.

## Reproduce and test locally

From the repository root, using the previously preserved local T04 inputs:

```bash
task_reconstruction=/tmp/a921-stage1-review
python3 -B "$HOME/Workspace/Honor MagicBook/audits/2026-11-15-t04-a921-reconstruction-235617/reproduce.py" "$task_reconstruction"
git -C "$task_reconstruction/tree" apply --check "$PWD/research/a921-tls-diagnostics/0102-fpcmoh-validate-tls-input-and-stop-on-error.patch"
git -C "$task_reconstruction/tree" apply "$PWD/research/a921-tls-diagnostics/0102-fpcmoh-validate-tls-input-and-stop-on-error.patch"
python3 -B research/a921-tls-diagnostics/test_diagnostics.py "$task_reconstruction/tree/libfprint/drivers/fpcmoh/fpc.c" --sanitize
```

The destination must be new; T04 refuses to overwrite it. Existing dependencies
used: Python 3, Git, a C compiler, pkg-config and GLib development files. The
sanitized run additionally needs compiler AddressSanitizer/UBSan support.
Nothing is downloaded or installed by these commands.

The harness compiles the actual functions extracted from the supplied C file
and the unchanged TLS-connect/handshake-start case bodies. USB, SSM boundary
operations, event parsers and matcher calls are offline test doubles. Actual
length propagation, return handling, copies, frees and decisions remain real C
code. Parser implementations, the complete SSM lifecycle, cryptographic
functions and hardware behavior are outside these tests. No vendor library is
loaded or linked by the harness.

20 cases cover response lengths -1/0/1/27/28/119/121/122; missing data; USB error
ownership; short-transfer policy; positive and negative host-connect errors;
normal handshake progression; FIFO allocation failures; absent/skipped key;
and INIT/hello parse failures. Regressions were observed failing before fixes.

A separate Meson check compiled the complete modified `fpc.c` object with the
real libfprint/GLib/gusb headers and an empty local link-discovery stub. No
shared driver was linked, installed or run. Upstream driver integration tests
were not run; GObject introspection is unavailable locally. These checks do
not establish a functioning a921 driver or successful enroll/verify.

`build.sh`, normal patches, CI and system configuration are unchanged. This
research directory is intentionally outside the normal patch list. No commit
or publication is implied.
