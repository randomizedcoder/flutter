// Shared helpers for the libFuzzer harnesses in this directory.
//
// FUZZ_ASSERT turns a broken invariant into a crash with a message, so
// libFuzzer saves the input. Harness-level invariants are checked with this,
// never with assert() (NDEBUG would compile those out).

#ifndef FLUTTER_NIX_FUZZ_COMMON_H_
#define FLUTTER_NIX_FUZZ_COMMON_H_

#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>

#define FUZZ_ASSERT(cond, ...)                                     \
  do {                                                             \
    if (!(cond)) {                                                 \
      std::fprintf(stderr, "FUZZ_ASSERT failed: %s (%s:%d): ",     \
                   #cond, __FILE__, __LINE__);                     \
      std::fprintf(stderr, __VA_ARGS__);                           \
      std::fprintf(stderr, "\n");                                  \
      std::abort();                                                \
    }                                                              \
  } while (0)

// Byte-at-a-time reader over the fuzz input, for harnesses that interpret
// the input as a sequence of operations. Reads past the end return 0.
class FuzzInput {
 public:
  FuzzInput(const uint8_t* data, size_t size) : data_(data), size_(size) {}

  bool empty() const { return pos_ >= size_; }
  size_t remaining() const { return size_ - pos_; }

  uint8_t u8() { return pos_ < size_ ? data_[pos_++] : 0; }
  uint16_t u16() { return static_cast<uint16_t>(u8() | (u8() << 8)); }
  uint32_t u32() {
    return static_cast<uint32_t>(u16()) | (static_cast<uint32_t>(u16()) << 16);
  }

  // Up to max_len raw bytes.
  std::string bytes(size_t max_len) {
    size_t n = u8();
    if (n > max_len) {
      n = max_len;
    }
    if (n > remaining()) {
      n = remaining();
    }
    std::string s(reinterpret_cast<const char*>(data_ + pos_), n);
    pos_ += n;
    return s;
  }

 private:
  const uint8_t* data_;
  size_t size_;
  size_t pos_ = 0;
};

#endif  // FLUTTER_NIX_FUZZ_COMMON_H_
