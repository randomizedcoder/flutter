// borrIR self-test, negative control: the corrected borrir_bad.cc.
// analysis-borrir must report no use-after-free / double free here.

#include <cstdlib>
#include <cstring>

extern "C" void sink(char* p);

extern "C" char use_after_free(size_t n) {
  char* p = static_cast<char*>(malloc(n));
  if (p == nullptr) {
    return 0;
  }
  memset(p, 'a', n);
  sink(p);
  free(p);
  return 1;
}

extern "C" void double_free(size_t n) {
  char* p = static_cast<char*>(malloc(n));
  free(p);
}
