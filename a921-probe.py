#!/usr/bin/env python3
import sys, pathlib
p = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else
    "build/libfprint-src/libfprint/drivers/fpcmoh/fpc.c")
s = p.read_text()
changed = False

m1 = "  int ret = fpc_init_evt_handler (device, transfer->buffer, transfer->actual_length);\n"
dump = ('  { GString *h = g_string_new (NULL); for (gsize i = 0; i < transfer->actual_length && i < 96; i++) '
        'g_string_append_printf (h, "%02x ", transfer->buffer[i]); '
        'fp_dbg ("INIT raw (%" G_GSIZE_FORMAT " bytes): %s", (gsize) transfer->actual_length, h->str); '
        'g_string_free (h, TRUE); }\n')
if "INIT raw" not in s:
    assert s.count(m1) == 1, "не найдено место для INIT raw"
    s = s.replace(m1, dump + m1); changed = True

func = r'''
static void
fpc_a921_probe_cb (FpiUsbTransfer *transfer, FpDevice *device,
                   gpointer user_data, GError *error)
{
  if (error)
    {
      fp_dbg ("a921-probe: bulk IN before 0x0b: nothing (%s)", error->message);
      g_clear_error (&error);
    }
  else
    {
      GString *h = g_string_new (NULL);
      for (gsize i = 0; i < transfer->actual_length && i < 96; i++)
        g_string_append_printf (h, "%02x ", transfer->buffer[i]);
      fp_dbg ("a921-probe: bulk IN before 0x0b: %" G_GSIZE_FORMAT " bytes: %s",
              (gsize) transfer->actual_length, h->str);
      g_string_free (h, TRUE);
    }
  fpc_read_0b (transfer->ssm, device);
}
'''
anchor = "\n\nstatic int\nfpc_init_evt_handler (FpDevice *device, uint8_t *data, uint32_t len)\n"
if "fpc_a921_probe_cb" not in s:
    assert s.count(anchor) == 1, "не найдено место для fpc_a921_probe_cb"
    s = s.replace(anchor, "\n" + func + anchor); changed = True

m2 = "    case FPC_INIT_INIT:\n      fpc_read_0b (ssm, device);\n      break;\n"
r2 = ("    case FPC_INIT_INIT:\n      {\n"
      "        FpiUsbTransfer *t = fpi_usb_transfer_new (device);\n"
      "        t->ssm = ssm;\n"
      "        fpi_usb_transfer_fill_bulk (t, EP_IN, EP_IN_MAX_BUF_SIZE);\n"
      "        fpi_usb_transfer_submit (t, 500, NULL, fpc_a921_probe_cb, NULL);\n"
      "      }\n      break;\n")
if m2 in s:
    assert s.count(m2) == 1
    s = s.replace(m2, r2); changed = True
elif r2 not in s:
    sys.exit("не найдено место FPC_INIT_INIT")

m3 = "  if (fpi_ssm_get_error (ssm))\n    error = fpi_ssm_get_error (ssm);\n\n  fpi_device_open_complete (dev, error);\n"
r3 = "  fpi_device_open_complete (dev, error);\n"
if m3 in s:
    s = s.replace(m3, r3); changed = True

if changed:
    p.write_text(s)
print("OK:", "изменено" if changed else "уже применено",
      "| INIT raw:", s.count("INIT raw"),
      "| probe_cb:", s.count("fpc_a921_probe_cb"),
      "| double-free fix:", "fpi_ssm_get_error (ssm))\n    error" not in s)
