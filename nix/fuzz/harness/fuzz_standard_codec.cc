// client_wrapper StandardMessageCodec / StandardMethodCodec decoders
// (shell/platform/common/client_wrapper/standard_codec.cc), used by
// desktop (Windows, and C++ plugins) for platform-channel messages.
//
// Input: one encoded message. First byte selects the entry point:
//   0: DecodeMessage            1: DecodeMethodCall
//   2: DecodeAndProcessResponseEnvelope
//
// Invariant: anything that decodes re-encodes to bytes that decode to a
// value that re-encodes identically (encode . decode is idempotent on its
// own output). Compared on bytes, so NaN payloads are fine.

#include <memory>
#include <vector>

#include "flutter/shell/platform/common/client_wrapper/include/flutter/method_result_functions.h"
#include "flutter/shell/platform/common/client_wrapper/include/flutter/standard_message_codec.h"
#include "flutter/shell/platform/common/client_wrapper/include/flutter/standard_method_codec.h"
#include "fuzz_common.h"

using flutter::EncodableValue;
using flutter::StandardMessageCodec;
using flutter::StandardMethodCodec;

static void CheckMessageRoundTrip(const EncodableValue& value) {
  const auto& codec = StandardMessageCodec::GetInstance();
  auto first = codec.EncodeMessage(value);
  FUZZ_ASSERT(first != nullptr, "encode of a decoded value failed");
  auto again = codec.DecodeMessage(*first);
  FUZZ_ASSERT(again != nullptr, "decode of our own encoding failed");
  auto second = codec.EncodeMessage(*again);
  FUZZ_ASSERT(*first == *second, "re-encoding differs (%zu vs %zu bytes)",
              first->size(), second->size());
}

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
  if (size < 1) {
    return 0;
  }
  const uint8_t mode = data[0] % 3;
  const uint8_t* msg = data + 1;
  const size_t msg_size = size - 1;

  switch (mode) {
    case 0: {
      auto value = StandardMessageCodec::GetInstance().DecodeMessage(msg, msg_size);
      if (value) {
        CheckMessageRoundTrip(*value);
      }
      break;
    }
    case 1: {
      auto call = StandardMethodCodec::GetInstance().DecodeMethodCall(msg, msg_size);
      if (call && call->arguments()) {
        CheckMessageRoundTrip(*call->arguments());
      }
      break;
    }
    case 2: {
      flutter::MethodResultFunctions<EncodableValue> result(
          [](const EncodableValue* v) {
            if (v) CheckMessageRoundTrip(*v);
          },
          [](const std::string&, const std::string&, const EncodableValue* d) {
            if (d) CheckMessageRoundTrip(*d);
          },
          []() {});
      StandardMethodCodec::GetInstance().DecodeAndProcessResponseEnvelope(
          msg, msg_size, &result);
      break;
    }
  }
  return 0;
}
