#!/usr/bin/env python3
"""Compile actual diagnostic functions/state branches against offline boundaries."""
import argparse
from pathlib import Path
import shlex
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent


def extract_function(source, name):
    marker = '\n' + name + ' ('
    start = source.index(marker)
    start = source.rfind('\nstatic ', 0, start) + 1
    body = source.index('\n{', start)
    depth = 0
    for end in range(body + 1, len(source)):
        depth += (source[end] == '{') - (source[end] == '}')
        if depth == 0:
            return source[start:end + 1]
    raise ValueError('unterminated function: ' + name)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path, help='reconstructed libfprint/drivers/fpcmoh/fpc.c')
    parser.add_argument('--case', help='run one GLib test path')
    parser.add_argument('--sanitize', action='store_true', help='enable address/undefined sanitizers')
    args = parser.parse_args()
    source = args.source.read_text()
    functions = [extract_function(source, name) for name in (
        'fpc_cmd_init_cb', 'fpi_ssm_hello_receive_cb', 'fpc_connect_tls', 'fpc_read_0b_cb', 'fpc_read_0b', 'fpc_a921_probe_cb', 'fpc_tls_init')]
    state_function = extract_function(source, 'fpc_init_sm_run_state')
    first = state_function.index('    case FPC_INIT_TLS_CONNECT:')
    last = state_function.index('    case FPC_INIT_TLS_HANDSHAKE_WAIT4HELLO:')
    # Compile these original case bodies unchanged; unrelated image/TEE states are excluded.
    states = ('static void run_tls_states(FpiSsm *ssm, FpDevice *device) {\n'
              '  int status = 0; FpiDeviceFpcMoh *self = FPI_DEVICE_FPCMOH(device);\n'
              '  (void) status; (void) self; switch (ssm->state) {\n' +
              state_function[first:last] + '  default: g_assert_not_reached(); }\n}\n')
    flags = shlex.split(subprocess.check_output(['pkg-config', '--cflags', '--libs', 'glib-2.0'], text=True))
    with tempfile.TemporaryDirectory(prefix='a921-diagnostics-') as directory:
        scratch = Path(directory)
        (scratch / 'driver-under-test.h').write_text('\n\n'.join(functions) + '\n' + states)
        binary = scratch / 'test-diagnostics'
        command = ['cc', '-std=c11', '-Wall', '-Wextra', '-Werror', '-Wno-unused-parameter',
                   '-Wno-sign-compare', '-Wno-unused-function', '-g', '-I', str(scratch), str(ROOT / 'harness.c'), '-o', str(binary), *flags]
        if args.sanitize:
            command += ['-fsanitize=address,undefined', '-fno-omit-frame-pointer']
        subprocess.run(command, check=True)
        subprocess.run([str(binary), *(['-p', args.case] if args.case else [])], check=True)


if __name__ == '__main__':
    main()
