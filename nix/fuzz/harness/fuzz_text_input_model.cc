// shell/platform/common/text_input_model.cc (+ text_range.h), the text
// editing state the Linux and Windows embedders keep for the focused text
// field. In an app it is driven by IME / keyboard events (local user) and by
// TextInput.setEditingState from the framework.
//
// Input: a sequence of operations. Byte 0 picks the mode:
//   bit 0  0: strings are well-formed UTF-16 (surrogates only as pairs), as
//             the Linux embedder produces from GTK's UTF-8
//          1: raw UTF-16 code units, lone surrogates allowed
//   bit 1  0: "protocol" mode: only calls the shipped embedders (Linux
//             fl_text_input_handler.cc, windows/text_input_plugin.cc, macOS
//             FlutterTextInputPlugin.mm) make, in states where they make
//             them: UpdateComposingText / CommitComposing only while
//             composing; AddCodePoint only '\n'; no Delete, Backspace,
//             MoveCursorForward or MoveCursorBack (only the GLFW example
//             embedder calls those). Offsets are still arbitrary: the
//             framework (TextInput.setEditingState) and IMEs supply them.
//          1: any public method in any state (API contract only)
// The mode is printed with every assertion so crashes can be bucketed.
//
// After every operation the harness checks that the selection and (while
// composing) the composing range lie inside the text. TextInputModel's
// methods index text_ with these, so a range past the end is the bug class
// this harness exists for. GetText()/GetCursorOffset() (UTF-16 -> UTF-8) are
// only called in well-formed mode: they throw on lone surrogates by design
// of std::wstring_convert.

#include <string>

#include "flutter/shell/platform/common/text_input_model.h"
#include "flutter/shell/platform/common/text_range.h"
#include "fuzz_common.h"

using flutter::TextInputModel;
using flutter::TextRange;

static std::u16string MakeText(FuzzInput& in, bool raw) {
  std::u16string s;
  size_t n = in.u8() % 16;
  for (size_t i = 0; i < n && !in.empty(); i++) {
    uint8_t kind = in.u8();
    if (raw) {
      // Bias towards surrogates and small ASCII.
      switch (kind % 4) {
        case 0: s.push_back(static_cast<char16_t>(0xD800 | (in.u8() & 0x3))); break;
        case 1: s.push_back(static_cast<char16_t>(0xDC00 | (in.u8() & 0x3))); break;
        case 2: s.push_back(static_cast<char16_t>('a' + in.u8() % 3)); break;
        default: s.push_back(static_cast<char16_t>(in.u16())); break;
      }
    } else if (kind % 3 == 0) {
      // A supplementary-plane code point as a surrogate pair.
      s.push_back(static_cast<char16_t>(0xD800 | (in.u8() & 0x3)));
      s.push_back(static_cast<char16_t>(0xDC00 | (in.u8() & 0x3)));
    } else {
      char16_t c = static_cast<char16_t>(kind % 3 == 1 ? 'a' + in.u8() % 3
                                                       : in.u16());
      if (c >= 0xD800 && c <= 0xDFFF) {
        c = u'?';
      }
      s.push_back(c);
    }
  }
  return s;
}

// Well-formed UTF-16 -> UTF-8, independent of fml::Utf16ToUtf8 so SetText's
// own conversion is what gets exercised.
static std::string ToUtf8(const std::u16string& s) {
  std::string out;
  for (size_t i = 0; i < s.size(); i++) {
    char32_t c = s[i];
    if (c >= 0xD800 && c <= 0xDBFF && i + 1 < s.size()) {
      c = 0x10000 + ((c - 0xD800) << 10) + (s[++i] - 0xDC00);
    }
    if (c < 0x80) {
      out.push_back(static_cast<char>(c));
    } else if (c < 0x800) {
      out.push_back(static_cast<char>(0xC0 | (c >> 6)));
      out.push_back(static_cast<char>(0x80 | (c & 0x3F)));
    } else if (c < 0x10000) {
      out.push_back(static_cast<char>(0xE0 | (c >> 12)));
      out.push_back(static_cast<char>(0x80 | ((c >> 6) & 0x3F)));
      out.push_back(static_cast<char>(0x80 | (c & 0x3F)));
    } else {
      out.push_back(static_cast<char>(0xF0 | (c >> 18)));
      out.push_back(static_cast<char>(0x80 | ((c >> 12) & 0x3F)));
      out.push_back(static_cast<char>(0x80 | ((c >> 6) & 0x3F)));
      out.push_back(static_cast<char>(0x80 | (c & 0x3F)));
    }
  }
  return out;
}

// Offsets are kept small so they often land inside the text, including in
// the middle of a surrogate pair.
static size_t Pos(FuzzInput& in) { return in.u8() % 20; }

static const char* const kOpNames[] = {
    "SetText",       "SetSelection",      "SetComposingRange",
    "BeginComposing", "UpdateComposingText(sel)", "CommitComposing",
    "EndComposing",  "AddCodePoint",      "AddText",
    "Delete",        "DeleteSurrounding", "Backspace",
    "MoveCursorBack", "MoveCursorForward", "MoveCursorToBeginning",
    "MoveCursorToEnd", "SelectToBeginning", "SelectToEnd",
    "GetText",       "UpdateComposingText"};

// FUZZ_TRACE=1 prints each operation and the resulting state (for turning a
// crash input into a readable repro).
static void Trace(const TextInputModel& m, uint8_t op) {
  static const bool on = std::getenv("FUZZ_TRACE") != nullptr;
  if (!on) {
    return;
  }
  std::fprintf(stderr, "%-26s len=%zu sel=(%zu,%zu) composing=%d comp=(%zu,%zu)\n",
               kOpNames[op], m.text_range().end(), m.selection().base(),
               m.selection().extent(), m.composing(), m.composing_range().base(),
               m.composing_range().extent());
}

static const char* ModeName(uint8_t mode) {
  static const char* const kNames[] = {"wellformed+protocol", "raw+protocol",
                                       "wellformed+any", "raw+any"};
  return kNames[mode & 3];
}

static void CheckInvariants(const TextInputModel& m, uint8_t op,
                            uint8_t mode) {
  Trace(m, op);
  const size_t len = m.text_range().end();
  FUZZ_ASSERT(m.selection().end() <= len,
              "[%s] after %s: selection (%zu,%zu) past text length %zu",
              ModeName(mode), kOpNames[op], m.selection().base(),
              m.selection().extent(), len);
  if (m.composing()) {
    FUZZ_ASSERT(m.composing_range().end() <= len,
                "[%s] after %s: composing (%zu,%zu) past text length %zu",
                ModeName(mode), kOpNames[op], m.composing_range().base(),
                m.composing_range().extent(), len);
  }
}

extern "C" int LLVMFuzzerTestOneInput(const uint8_t* data, size_t size) {
  FuzzInput in(data, size);
  const uint8_t mode = in.u8() & 3;
  const bool raw = mode & 1;
  const bool any = mode & 2;
  TextInputModel m;
  // Printed by abort paths outside the harness (FML_CHECK, uncaught
  // exceptions) too, so every crash can be bucketed by mode.
  if (std::getenv("FUZZ_TRACE") != nullptr) {
    std::fprintf(stderr, "mode %s\n", ModeName(mode));
  }

  for (int steps = 0; steps < 64 && !in.empty(); steps++) {
    uint8_t op = in.u8() % 20;
    if (!any) {
      if (!m.composing() && (op == 4 || op == 5 || op == 19)) {
        continue;
      }
      if (op == 9 || op == 11 || op == 12 || op == 13) {
        continue;
      }
    }
    switch (op) {
      case 0: {
        // SetText takes UTF-8; only well-formed text can be expressed.
        std::u16string t = MakeText(in, false);
        TextRange sel(Pos(in), Pos(in));
        TextRange comp(Pos(in), Pos(in));
        m.SetText(ToUtf8(t), sel, comp);
        break;
      }
      case 1: m.SetSelection(TextRange(Pos(in), Pos(in))); break;
      case 2: m.SetComposingRange(TextRange(Pos(in), Pos(in)), Pos(in)); break;
      case 3: m.BeginComposing(); break;
      case 4: {
        std::u16string t = MakeText(in, raw);
        m.UpdateComposingText(t, TextRange(Pos(in), Pos(in)));
        break;
      }
      case 5: m.CommitComposing(); break;
      case 6: m.EndComposing(); break;
      case 7: m.AddCodePoint(any ? in.u32() % 0x110000 : U'\n'); break;
      case 8: m.AddText(MakeText(in, raw)); break;
      case 9: m.Delete(); break;
      case 10: {
        int offset = static_cast<int8_t>(in.u8()) % 12;
        int count = in.u8() % 12;
        m.DeleteSurrounding(offset, count);
        break;
      }
      case 11: m.Backspace(); break;
      case 12: m.MoveCursorBack(); break;
      case 13: m.MoveCursorForward(); break;
      case 14: m.MoveCursorToBeginning(); break;
      case 15: m.MoveCursorToEnd(); break;
      case 16: m.SelectToBeginning(); break;
      case 17: m.SelectToEnd(); break;
      case 18:
        if (!raw) {
          (void)m.GetText();
          (void)m.GetCursorOffset();
        }
        break;
      case 19: m.UpdateComposingText(MakeText(in, raw)); break;
    }
    CheckInvariants(m, op, mode);
  }
  return 0;
}
