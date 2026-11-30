// JSON platform-channel codecs, both implementations:
//   - shell/platform/common/json_message_codec.cc, json_method_codec.cc
//     (rapidjson::Document; Windows embedder, C++ plugins)
//   - shell/platform/linux/fl_json_message_codec.cc, fl_json_method_codec.cc
//     (rapidjson::Reader SAX; Linux embedder; used for e.g. the
//     flutter/textinput and flutter/platform channels)
//
// Input: first byte selects the entry point; the rest is the JSON text.
//   0: common JsonMessageCodec::DecodeMessage (+ re-encode/decode)
//   1: common JsonMethodCodec::DecodeMethodCall
//   2: fl_json_message_codec_decode (+ re-encode/decode)
//   3: fl_json_method_codec decode_method_call / decode_response
//   4: common JsonMethodCodec::DecodeAndProcessResponseEnvelope

#include <memory>
#include <string>
#include <vector>

#include "flutter/shell/platform/common/client_wrapper/include/flutter/method_result_functions.h"
#include "flutter/shell/platform/common/json_message_codec.h"
#include "flutter/shell/platform/common/json_method_codec.h"
#include "flutter/shell/platform/linux/fl_method_codec_private.h"
#include "flutter/shell/platform/linux/public/flutter_linux/fl_json_message_codec.h"
#include "flutter/shell/platform/linux/public/flutter_linux/fl_json_method_codec.h"
#include "flutter/shell/platform/linux/public/flutter_linux/fl_method_response.h"
#include "fuzz_common.h"

static void CommonMessage(const uint8_t* msg, size_t size) {
  const auto& codec = flutter::JsonMessageCodec::GetInstance();
  auto doc = codec.DecodeMessage(msg, size);
  if (!doc) {
    return;
  }
  auto first = codec.EncodeMessage(*doc);
  FUZZ_ASSERT(first != nullptr, "encode of a decoded document failed");
  auto again = codec.DecodeMessage(*first);
  FUZZ_ASSERT(again != nullptr, "decode of our own encoding failed");
  // No byte-equality check: rapidjson's default (not full-precision) number
  // parsing can move a double by an ulp per round trip, so re-encodings of
  // long numbers legitimately differ.
  auto second = codec.EncodeMessage(*again);
  FUZZ_ASSERT(second != nullptr, "re-encode failed");
}

static void CommonMethodCall(const uint8_t* msg, size_t size) {
  auto call = flutter::JsonMethodCodec::GetInstance().DecodeMethodCall(msg, size);
  (void)call;
}

static void CommonResponse(const uint8_t* msg, size_t size) {
  const auto& codec = flutter::JsonMethodCodec::GetInstance();
  flutter::MethodResultFunctions<rapidjson::Document> result(
      [](const rapidjson::Document*) {},
      [](const std::string&, const std::string&, const rapidjson::Document*) {},
      []() {});
  codec.DecodeAndProcessResponseEnvelope(msg, size, &result);
}

static FlJsonMessageCodec* fl_json() {
  static FlJsonMessageCodec* codec = fl_json_message_codec_new();
  return codec;
}

static void LinuxMessage(const std::string& text) {
  g_autoptr(GError) error = nullptr;
  g_autoptr(FlValue) value =
      fl_json_message_codec_decode(fl_json(), text.c_str(), &error);
  FUZZ_ASSERT((value == nullptr) == (error != nullptr),
              "decode must return a value xor set an error");
  if (value == nullptr) {
    return;
  }
  g_autofree gchar* first = fl_json_message_codec_encode(fl_json(), value, &error);
  if (first == nullptr) {
    // Encoding legitimately fails for values JSON cannot hold (none should
    // come out of the decoder, so report it).
    FUZZ_ASSERT(false, "encode of a decoded value failed: %s",
                error ? error->message : "?");
  }
  g_autoptr(FlValue) again = fl_json_message_codec_decode(fl_json(), first, &error);
  FUZZ_ASSERT(again != nullptr, "decode of our own encoding failed: %s",
              error ? error->message : "?");
  // As above: numbers make byte equality too strict.
  g_autofree gchar* second = fl_json_message_codec_encode(fl_json(), again, &error);
  FUZZ_ASSERT(second != nullptr, "re-encode failed: %s",
              error ? error->message : "?");
}

static void LinuxMethod(const uint8_t* msg, size_t size) {
  static FlJsonMethodCodec* codec = fl_json_method_codec_new();
  g_autoptr(GBytes) message = g_bytes_new(msg, size);
  {
    g_autoptr(GError) error = nullptr;
    g_autofree gchar* name = nullptr;
    g_autoptr(FlValue) args = nullptr;
    gboolean ok = fl_method_codec_decode_method_call(
        FL_METHOD_CODEC(codec), message, &name, &args, &error);
    FUZZ_ASSERT(ok == (error == nullptr),
                "decode_method_call must return TRUE xor set an error");
  }
  {
    g_autoptr(GError) error = nullptr;
    g_autoptr(FlMethodResponse) response =
        fl_method_codec_decode_response(FL_METHOD_CODEC(codec), message, &error);
    FUZZ_ASSERT((response == nullptr) == (error != nullptr),
                "decode_response must return a response xor set an error");
  }
}

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
  if (size < 1) {
    return 0;
  }
  const uint8_t mode = data[0] % 5;
  // Exact-size heap copy: an over-read past the JSON text is visible to ASan.
  std::vector<uint8_t> msg(data + 1, data + size);

  switch (mode) {
    case 0:
      CommonMessage(msg.data(), msg.size());
      break;
    case 1:
      CommonMethodCall(msg.data(), msg.size());
      break;
    case 2:
      // The public API takes a NUL-terminated string.
      LinuxMessage(std::string(msg.begin(), msg.end()));
      break;
    case 3:
      LinuxMethod(msg.data(), msg.size());
      break;
    case 4:
      CommonResponse(msg.data(), msg.size());
      break;
  }
  return 0;
}
