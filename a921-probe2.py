#!/usr/bin/env python3
import sys, pathlib
p = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else
    "build/libfprint-src/libfprint/drivers/fpcmoh/fpc.c")
s = p.read_text()
old = "      g_string_free (h, TRUE);\n    }\n  fpc_read_0b (transfer->ssm, device);\n}\n"
new = ("      g_string_free (h, TRUE);\n    }\n"
       "  if (fpc_x_env (\"FPC_A921_SKIP_0B\", 0))\n    {\n"
       "      fp_dbg (\"a921-probe: skipping 0x0b, tls_data left zeroed\");\n"
       "      memset (FPI_DEVICE_FPCMOH (device)->dev_ctx->tls_data, 0, 121);\n"
       "      fpi_ssm_next_state (transfer->ssm);\n      return;\n    }\n"
       "  fpc_read_0b (transfer->ssm, device);\n}\n")
if "FPC_A921_SKIP_0B" in s:
    print("OK: уже применено")
else:
    assert s.count(old) == 1, "не найден fpc_a921_probe_cb — сначала a921-probe.py"
    p.write_text(s.replace(old, new)); print("OK: изменено")
