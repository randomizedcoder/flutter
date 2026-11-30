// Linux embedder FlStandardMessageCodec / FlStandardMethodCodec decoders
// (shell/platform/linux/fl_standard_message_codec.cc,
// fl_standard_method_codec.cc). These decode platform-channel messages from
// the app's Dart side for GTK plugins.
//
// Input: first byte selects the entry point:
//   0: fl_message_codec_decode_message
//   1: fl_method_codec_decode_method_call
//   2: fl_method_codec_decode_response
//
// Invariant: a decoded value re-encodes, and that encoding decodes and
// re-encodes to the same bytes.

#include "flutter/shell/platform/linux/fl_method_codec_private.h"
#include "flutter/shell/platform/linux/public/flutter_linux/fl_method_response.h"
#include "flutter/shell/platform/linux/public/flutter_linux/fl_standard_message_codec.h"
#include "flutter/shell/platform/linux/public/flutter_linux/fl_standard_method_codec.h"
#include "fuzz_common.h"

static FlMessageCodec* message_codec() {
  static FlStandardMessageCodec* codec = fl_standard_message_codec_new();
  return FL_MESSAGE_CODEC(codec);
}

static FlMethodCodec* method_codec() {
  static FlStandardMethodCodec* codec = fl_standard_method_codec_new();
  return FL_METHOD_CODEC(codec);
}

static void CheckRoundTrip(FlValue* value) {
  if (value == nullptr) {
    return;
  }
  g_autoptr(GError) error = nullptr;
  g_autoptr(GBytes) first =
      fl_message_codec_encode_message(message_codec(), value, &error);
  FUZZ_ASSERT(first != nullptr, "encode of a decoded value failed: %s",
              error ? error->message : "?");
  g_autoptr(FlValue) again =
      fl_message_codec_decode_message(message_codec(), first, &error);
  FUZZ_ASSERT(again != nullptr, "decode of our own encoding failed: %s",
              error ? error->message : "?");
  g_autoptr(GBytes) second =
      fl_message_codec_encode_message(message_codec(), again, &error);
  FUZZ_ASSERT(second != nullptr && g_bytes_equal(first, second),
              "re-encoding differs");
}

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
  if (size < 1) {
    return 0;
  }
  const uint8_t mode = data[0] % 3;
  // Exact-size copy so ASan sees reads past the message end.
  g_autoptr(GBytes) message = g_bytes_new(data + 1, size - 1);
  g_autoptr(GError) error = nullptr;

  switch (mode) {
    case 0: {
      g_autoptr(FlValue) value =
          fl_message_codec_decode_message(message_codec(), message, &error);
      FUZZ_ASSERT((value == nullptr) == (error != nullptr),
                  "decode must return a value xor set an error");
      CheckRoundTrip(value);
      break;
    }
    case 1: {
      g_autofree gchar* name = nullptr;
      g_autoptr(FlValue) args = nullptr;
      gboolean ok = fl_method_codec_decode_method_call(method_codec(), message,
                                                       &name, &args, &error);
      FUZZ_ASSERT(ok == (error == nullptr),
                  "decode_method_call must return TRUE xor set an error");
      if (ok) {
        FUZZ_ASSERT(name != nullptr, "decoded call has no name");
        CheckRoundTrip(args);
      }
      break;
    }
    case 2: {
      g_autoptr(FlMethodResponse) response =
          fl_method_codec_decode_response(method_codec(), message, &error);
      FUZZ_ASSERT((response == nullptr) == (error != nullptr),
                  "decode_response must return a response xor set an error");
      if (response) {
        g_autoptr(GError) result_error = nullptr;
        // NULL for error responses; the error details are owned by response.
        FlValue* result =
            fl_method_response_get_result(response, &result_error);
        CheckRoundTrip(result);
      }
      break;
    }
  }
  return 0;
}
