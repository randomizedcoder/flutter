// borrIR self-test, positive control: every function has one ownership bug
// that analysis-borrir must report. Compiled with the engine-ir flags as
// C++ (extern "C" keeps the names the self-test table looks for).

#include <cstdlib>
#include <cstring>

extern "C" void sink(char* p);

// E0002: use after free
extern "C" char use_after_free(size_t n) {
  char* p = static_cast<char*>(malloc(n));
  if (p == nullptr) {
    return 0;
  }
  memset(p, 'a', n);
  free(p);
  sink(p);
  return 1;
}

// E0002: double free
extern "C" void double_free(size_t n) {
  char* p = static_cast<char*>(malloc(n));
  free(p);
  free(p);
}
