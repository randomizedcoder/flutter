// fml string codecs and command-line parsing:
//   fml/base32.cc       Base32Encode / Base32Decode (round trip)
//   fml/hex_codec.cc    HexEncode
//   fml/string_conversion.cc  Utf8ToUtf16 / Utf16ToUtf8 (round trip on
//                       valid UTF-8)
//   fml/command_line.cc CommandLineFromIterators (NUL-separated args)
//
// Byte 0 selects the target; the rest is the input.
//
// Utf8ToUtf16 is built on std::wstring_convert, which throws
// std::range_error on invalid UTF-8. That is documented behaviour of the
// standard library, so the harness catches range_error only; under the
// engine's -fno-exceptions build the same input aborts (FINDINGS.md).

#include <stdexcept>
#include <string>
#include <vector>

#include "flutter/fml/base32.h"
#include "flutter/fml/command_line.h"
#include "flutter/fml/hex_codec.h"
#include "flutter/fml/string_conversion.h"
#include "fuzz_common.h"

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
  if (size < 1) {
    return 0;
  }
  const uint8_t mode = data[0] % 4;
  // std::string: every production caller passes one (NUL-terminated).
  const std::string input(reinterpret_cast<const char*>(data + 1), size - 1);

  switch (mode) {
    case 0: {
      auto enc = fml::Base32Encode(input);
      FUZZ_ASSERT(enc.first, "Base32Encode failed");
      auto dec = fml::Base32Decode(enc.second);
      FUZZ_ASSERT(dec.first, "Base32Decode of our own encoding failed");
      FUZZ_ASSERT(dec.second == input, "base32 round trip differs");
      (void)fml::Base32Decode(input);
      break;
    }
    case 1: {
      std::string hex = fml::HexEncode(input);
      FUZZ_ASSERT(hex.size() == input.size() * 2, "hex length %zu for %zu bytes",
                  hex.size(), input.size());
      break;
    }
    case 2: {
      std::u16string wide;
      try {
        wide = fml::Utf8ToUtf16(input);
      } catch (const std::range_error&) {
        return 0;  // invalid UTF-8
      }
      std::string back = fml::Utf16ToUtf8(wide);
      // wstring_convert works on the C string, so input is cut at the
      // first NUL (FINDINGS.md). libstdc++ also drops a truncated
      // multi-byte sequence at the end instead of throwing (libc++, which
      // the engine ships with, throws), so only a prefix is guaranteed.
      std::string prefix(input.c_str());
      FUZZ_ASSERT(prefix.compare(0, back.size(), back) == 0,
                  "UTF-8 round trip is not a prefix of the input (%zu vs %zu bytes)",
                  back.size(), prefix.size());
      break;
    }
    case 3: {
      std::vector<std::string> args;
      size_t start = 0;
      for (size_t i = 0; i <= input.size(); i++) {
        if (i == input.size() || input[i] == '\0') {
          args.push_back(input.substr(start, i - start));
          start = i + 1;
        }
      }
      auto cl = fml::CommandLineFromIterators(args.begin(), args.end());
      auto argv = fml::CommandLineToArgv(cl);
      (void)argv;
      break;
    }
  }
  return 0;
}
