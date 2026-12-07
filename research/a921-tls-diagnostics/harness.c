/* Offline boundary doubles only: no libusb, fprintd, dlopen or vendor library. */
#include <glib.h>
#include <stdint.h>
#include <string.h>

typedef struct { guint8 *tls_data; guint32 tls_data_len; void *enclave; } DEVICE_CONTEXT, *PDEVICE_CONTEXT;
typedef struct { PDEVICE_CONTEXT dev_ctx; } FpDevice;
typedef FpDevice FpiDeviceFpcMoh;
typedef struct { int state, next, failed; GError *error; } FpiSsm;
typedef struct {
  FpiSsm *ssm;
  guint8 *buffer;
  gssize length, actual_length;
  gboolean short_is_error;
} FpiUsbTransfer;
#define FPI_DEVICE_FPCMOH(d) (d)
#define FP_DEVICE_ERROR_GENERAL 1
#define G_USB_DEVICE_DIRECTION_DEVICE_TO_HOST 1
#define G_USB_DEVICE_REQUEST_TYPE_VENDOR 2
#define G_USB_DEVICE_RECIPIENT_DEVICE 0
#define CTRL_TIMEOUT 1000
#define FPC_INIT_TLS_CONNECT 4
#define FPC_INIT_TLS_HANDSHAKE_START 5
#define fp_dbg(...) ((void) 0)
#define fp_err(...) ((void) 0)

typedef void (*Callback)(FpiUsbTransfer *, FpDevice *, gpointer, GError *);
static int read_init_result, write_init_result, connect_result;
static int read_init_calls, write_init_calls, read_release_calls, write_release_calls, connect_calls;
static int handshake_commands;
static guint32 seen_len;
static guint8 seen_data[121];
static FpiUsbTransfer pending_transfer;
static Callback pending_callback;
static gboolean skip_0b;
static int parsed_result;
static int fpi_ssm_get_cur_state(FpiSsm *ssm) { return ssm->state; }
static void fpi_ssm_jump_to_state(FpiSsm *ssm, int state) { ssm->state = state; }
static int fpc_init_evt_handler(FpDevice *dev, guint8 *data, guint32 len) { return parsed_result; }
static int fpc_hello_evt_handler(FpDevice *dev, guint8 *data, guint32 len) { return parsed_result; }

static GError *fpi_device_error_new(int code) { return g_error_new_literal(g_quark_from_static_string("device"), code, "diagnostic failure"); }
static void fpi_ssm_mark_failed(FpiSsm *ssm, GError *error) { ssm->failed++; ssm->error = error; }
static void fpi_ssm_next_state(FpiSsm *ssm) { ssm->next++; ssm->state++; }
static int fpc_tls_buff_init(void) { read_init_calls++; return read_init_result; }
static int fpc_tls_write_buff_init(void) { write_init_calls++; return write_init_result; }
static int fpc_tls_buff_release(void) { read_release_calls++; return 0; }
static int fpc_tls_write_buff_release(void) { write_release_calls++; return 0; }
static int fpc_enclave_handle_tls_connection(void *enclave, guint8 *data, guint32 len) {
  connect_calls++; seen_len = len;
  g_assert_cmpuint(len, <=, sizeof seen_data);
  memcpy(seen_data, data, len);
  return connect_result;
}
static FpiUsbTransfer *fpi_usb_transfer_new(FpDevice *device) {
  memset(&pending_transfer, 0, sizeof pending_transfer);
  return &pending_transfer;
}
static void fpi_usb_transfer_fill_control(FpiUsbTransfer *t, int dir, int type, int recipient,
                                         int request, int value, int index, gsize len) {
  g_assert_cmpint(dir, ==, 1); g_assert_cmpint(type, ==, 2);
  g_assert_cmpint(recipient, ==, 0); g_assert_cmpint(request, ==, 0x0b);
  g_assert_cmpint(value, ==, 0); g_assert_cmpint(index, ==, 0);
  t->length = len;
}
static void fpi_usb_transfer_submit(FpiUsbTransfer *t, int timeout, gpointer cancel, Callback cb, gpointer data) {
  g_assert_cmpint(timeout, ==, CTRL_TIMEOUT);
  pending_callback = cb;
}
static gboolean fpc_x_env(const char *name, int fallback) { return skip_0b; }
static void fpi_ssm_usb_transfer_cb(FpiUsbTransfer *t, FpDevice *d, gpointer data, GError *error) { g_assert_not_reached(); }
static void fpc_write_ctrl(FpiSsm *ssm, FpDevice *device, int request, int value,
                           guint8 *data, gsize len, Callback cb, gpointer user) {
  g_assert_cmpint(request, ==, 0x05); g_assert_cmpint(value, ==, 1);
  g_assert_cmpuint(len, ==, 0); handshake_commands++;
}

#include "driver-under-test.h"

static void reset(void) {
  read_init_result = write_init_result = connect_result = 0;
  read_init_calls = write_init_calls = read_release_calls = write_release_calls = connect_calls = 0;
  handshake_commands = 0; seen_len = 0; skip_0b = FALSE; parsed_result = 0;
}
static DEVICE_CONTEXT context(void) {
  DEVICE_CONTEXT c = { .tls_data = g_malloc0(1000), .tls_data_len = 1000, .enclave = (void *)1 };
  memset(c.tls_data, 0xa5, 1000);
  return c;
}
static void receive_length(gconstpointer value) {
  gssize n = GPOINTER_TO_INT(value);
  reset(); DEVICE_CONTEXT c = context(); FpDevice d = { &c }; FpiSsm ssm = {0};
  guint8 bytes[122]; memset(bytes, 0x5a, sizeof bytes);
  /* Only actual bytes are accessible: sanitizers catch fixed-121 copies. */
  guint8 *payload = n > 0 ? g_memdup2(bytes, n) : NULL;
  FpiUsbTransfer t = { .ssm = &ssm, .buffer = payload, .length = 121, .actual_length = n };
  fpc_read_0b_cb(&t, &d, NULL, NULL);
  if (n >= 28 && n <= 121) {
    g_assert_cmpint(ssm.failed, ==, 0); g_assert_cmpint(ssm.next, ==, 1);
    g_assert_cmpuint(c.tls_data_len, ==, n);
    g_assert_cmpmem(c.tls_data, c.tls_data_len, bytes, n);
    g_assert_cmpint(fpc_connect_tls(&d, &c), ==, 0);
    g_assert_cmpuint(seen_len, ==, n);
    g_assert_cmpmem(seen_data, seen_len, bytes, n);
  } else {
    g_assert_cmpint(ssm.failed, ==, 1); g_assert_cmpint(ssm.next, ==, 0);
    g_assert_null(c.tls_data); g_assert_cmpuint(c.tls_data_len, ==, 0);
  }
  g_clear_error(&ssm.error); g_free(c.tls_data); g_free(payload);
}
static void transfer_error(void) {
  reset(); DEVICE_CONTEXT c = context(); FpDevice d = { &c }; FpiSsm ssm = {0};
  FpiUsbTransfer t = { .ssm = &ssm, .length = 121, .actual_length = 119 };
  GError *error = g_error_new_literal(g_quark_from_static_string("usb"), 7, "timeout");
  fpc_read_0b_cb(&t, &d, NULL, error);
  g_assert_true(ssm.error == error); g_assert_cmpint(ssm.failed, ==, 1);
  g_assert_cmpint(ssm.next, ==, 0); g_assert_null(c.tls_data); g_assert_cmpuint(c.tls_data_len, ==, 0);
  g_clear_error(&ssm.error);
}
static void missing_payload(void) {
  reset(); DEVICE_CONTEXT c = context(); FpDevice d = { &c }; FpiSsm ssm = {0};
  FpiUsbTransfer t = { .ssm = &ssm, .length = 121, .actual_length = 119 };
  fpc_read_0b_cb(&t, &d, NULL, NULL);
  g_assert_cmpint(ssm.failed, ==, 1); g_assert_cmpint(ssm.next, ==, 0);
  g_assert_null(c.tls_data); g_assert_cmpuint(c.tls_data_len, ==, 0);
  g_clear_error(&ssm.error);
}
static void request_short_response(void) {
  reset(); DEVICE_CONTEXT c = context(); FpDevice d = { &c }; FpiSsm ssm = {0};
  fpc_read_0b(&ssm, &d);
  g_assert_cmpint(pending_transfer.length, ==, 121);
  g_assert_false(pending_transfer.short_is_error);
  g_assert_true(pending_callback == fpc_read_0b_cb);
  g_assert_null(c.tls_data); g_assert_cmpuint(c.tls_data_len, ==, 0);
}
static void tls_failure(gconstpointer value) {
  int result = GPOINTER_TO_INT(value);
  reset(); DEVICE_CONTEXT c = context(); c.tls_data_len = 119;
  FpDevice d = { &c }; FpiSsm ssm = { .state = FPC_INIT_TLS_CONNECT };
  connect_result = result;
  run_tls_states(&ssm, &d);
  g_assert_cmpint(ssm.failed, ==, 1); g_assert_cmpint(ssm.next, ==, 0);
  g_assert_cmpint(handshake_commands, ==, 0);
  g_assert_cmpint(read_release_calls, ==, 1); g_assert_cmpint(write_release_calls, ==, 1);
  g_clear_error(&ssm.error); g_free(c.tls_data);
}
static void tls_success(void) {
  reset(); DEVICE_CONTEXT c = context(); c.tls_data_len = 121;
  FpDevice d = { &c }; FpiSsm ssm = { .state = FPC_INIT_TLS_CONNECT };
  run_tls_states(&ssm, &d);
  g_assert_cmpint(ssm.failed, ==, 0); g_assert_cmpint(ssm.next, ==, 1);
  g_assert_cmpint(read_release_calls, ==, 0); g_assert_cmpint(write_release_calls, ==, 0);
  run_tls_states(&ssm, &d); g_assert_cmpint(handshake_commands, ==, 1);
  g_free(c.tls_data);
}
static void init_errors(gconstpointer value) {
  int stage = GPOINTER_TO_INT(value);
  reset(); DEVICE_CONTEXT c = context(); c.tls_data_len = 119; FpDevice d = { &c };
  if (stage == 1) read_init_result = -1; else write_init_result = -1;
  g_assert_cmpint(fpc_connect_tls(&d, &c), ==, stage == 1 ? -2 : -4);
  g_assert_cmpint(connect_calls, ==, 0);
  g_assert_cmpint(write_init_calls, ==, stage == 1 ? 0 : 1);
  g_assert_cmpint(read_release_calls, ==, stage == 1 ? 0 : 1);
  g_assert_cmpint(write_release_calls, ==, 0);
  g_free(c.tls_data);
}
static void empty_key(void) {
  reset(); DEVICE_CONTEXT c = {0}; FpDevice d = { &c };
  g_assert_cmpint(fpc_tls_init(&d, &c), ==, 0);
  g_assert_null(c.tls_data); g_assert_cmpuint(c.tls_data_len, ==, 0);
  FpiSsm ssm = { .state = FPC_INIT_TLS_CONNECT };
  run_tls_states(&ssm, &d);
  g_assert_cmpint(ssm.failed, ==, 1); g_assert_cmpint(ssm.next, ==, 0);
  g_assert_cmpint(connect_calls, ==, 0); g_assert_cmpint(read_init_calls, ==, 0);
  g_clear_error(&ssm.error); g_free(c.tls_data);
}
static void skip_key(void) {
  reset(); skip_0b = TRUE; DEVICE_CONTEXT c = context(); FpDevice d = { &c };
  FpiSsm ssm = {0}; FpiUsbTransfer t = { .ssm = &ssm };
  fpc_a921_probe_cb(&t, &d, NULL, NULL);
  g_assert_null(c.tls_data); g_assert_cmpuint(c.tls_data_len, ==, 0);
  g_assert_cmpint(fpc_connect_tls(&d, &c), !=, 0);
  g_assert_cmpint(connect_calls, ==, 0);
}
static void parse_failure(gconstpointer value) {
  reset(); DEVICE_CONTEXT c = {0}; FpDevice d = { &c }; FpiSsm ssm = {0};
  guint8 payload[28] = {0};
  FpiUsbTransfer t = { .ssm = &ssm, .buffer = payload, .length = 28, .actual_length = 28 };
  parsed_result = -1;
  if (GPOINTER_TO_INT(value)) fpc_cmd_init_cb(&t, &d, NULL, NULL);
  else fpi_ssm_hello_receive_cb(&t, &d, NULL, NULL);
  g_assert_cmpint(ssm.failed, ==, 1); g_assert_cmpint(ssm.next, ==, 0);
  g_clear_error(&ssm.error);
}
int main(int argc, char **argv) {
  g_test_init(&argc, &argv, NULL);
  const int sizes[] = {119, 121, -1, 0, 1, 27, 28, 122};
  for (guint i = 0; i < G_N_ELEMENTS(sizes); i++) {
    char *name = g_strdup_printf("/receive/length-%d", sizes[i]);
    g_test_add_data_func(name, GINT_TO_POINTER(sizes[i]), receive_length); g_free(name);
  }
  g_test_add_func("/receive/usb-error", transfer_error);
  g_test_add_func("/receive/missing-payload", missing_payload);
  g_test_add_func("/receive/short-response-policy", request_short_response);
  g_test_add_data_func("/tls/failure-negative", GINT_TO_POINTER(-1), tls_failure);
  g_test_add_data_func("/tls/failure-positive", GINT_TO_POINTER(1), tls_failure);
  g_test_add_func("/tls/success", tls_success);
  g_test_add_data_func("/tls/read-init-error", GINT_TO_POINTER(1), init_errors);
  g_test_add_data_func("/tls/write-init-error", GINT_TO_POINTER(2), init_errors);
  g_test_add_func("/tls/empty-key", empty_key);
  g_test_add_func("/tls/skip-key", skip_key);
  g_test_add_data_func("/events/init-parse-error", GINT_TO_POINTER(1), parse_failure);
  g_test_add_data_func("/events/hello-parse-error", GINT_TO_POINTER(0), parse_failure);
  return g_test_run();
}
