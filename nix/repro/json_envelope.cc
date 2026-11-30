// Repro: common/json_method_codec.cc reads JSON values without checking
// their type.
//
// Built against libc++ with -fno-exceptions, twice (see default.nix):
// with assertions (RAPIDJSON_ASSERT is assert(), so a type mismatch aborts)
// and with -DNDEBUG, where the same call reads the wrong member of
// rapidjson's value union. Each row runs in a child and reports how it
// ended. EXPECT_NDEBUG selects which "expected" column is checked.
//
// Row 2 is the one an unmodified framework can produce: Dart's
// JSONMethodCodec.encodeErrorEnvelope writes [code, message, details], and
// message is null when a method handler throws PlatformException(code: ...)
// without a message. The Windows embedder decodes such a reply for
// System.requestAppExit (windows/platform_handler.cc, InvokeMethod with a
// result callback) on the JSON flutter/platform channel.

#include <sys/wait.h>
#include <unistd.h>

#include <csignal>
#include <cstdio>
#include <cstring>
#include <functional>
#include <string>

#include "flutter/shell/platform/common/client_wrapper/include/flutter/method_result_functions.h"
#include "flutter/shell/platform/common/json_method_codec.h"

using flutter::JsonMethodCodec;
using flutter::MethodResultFunctions;

struct Row {
  const char* description;
  const char* expected_assert;  // built with assertions
  const char* expected_ndebug;  // built with -DNDEBUG
  std::function<void()> run;
};

static const char* RunInChild(const std::function<void()>& fn) {
  std::fflush(stdout);
  pid_t pid = fork();
  if (pid == 0) {
    fn();
    _exit(0);
  }
  int status = 0;
  waitpid(pid, &status, 0);
  if (WIFEXITED(status) && WEXITSTATUS(status) == 0) return "ok";
  if (WIFSIGNALED(status)) {
    switch (WTERMSIG(status)) {
      case SIGABRT: return "abort";
      case SIGSEGV: return "segv";
      case SIGBUS: return "sigbus";
      case SIGTRAP: return "trap";
      case SIGILL: return "sigill";
    }
  }
  return "other";
}

static void DecodeResponse(const std::string& json) {
  MethodResultFunctions<rapidjson::Document> result(
      [](const rapidjson::Document*) {},
      [](const std::string&, const std::string&, const rapidjson::Document*) {},
      [] {});
  JsonMethodCodec::GetInstance().DecodeAndProcessResponseEnvelope(
      reinterpret_cast<const uint8_t*>(json.data()), json.size(), &result);
}

static void DecodeCall(const std::string& json) {
  (void)JsonMethodCodec::GetInstance().DecodeMethodCall(
      reinterpret_cast<const uint8_t*>(json.data()), json.size());
}

int main() {
#ifdef NDEBUG
  const bool ndebug = true;
#else
  const bool ndebug = false;
#endif
  const Row rows[] = {
      {"control: error envelope [\"code\",\"msg\",null]", "ok", "ok",
       [] { DecodeResponse(R"(["code","msg",null])"); }},
      {"error envelope with null message (PlatformException(code: 'x'))",
       "abort", "segv", [] { DecodeResponse(R"(["x",null,null])"); }},
      {"error envelope with a non-string code [1,\"m\",null]", "abort", "segv",
       [] { DecodeResponse(R"([1,"m",null])"); }},
      {"control: method call {\"method\":\"m\",\"args\":null}", "ok", "ok",
       [] { DecodeCall(R"({"method":"m","args":null})"); }},
      // Under NDEBUG FindMember walks an array's storage as if it held
      // members; with this input it finds nothing. The fuzzer's NDEBUG build
      // reached SEGVs from the same calls with other inputs.
      {"method call that is not an object: [1]", "abort", "ok",
       [] { DecodeCall("[1]"); }},
  };

  int failures = 0;
  for (const Row& r : rows) {
    const char* expected = ndebug ? r.expected_ndebug : r.expected_assert;
    const char* got = RunInChild(r.run);
    bool pass = std::strcmp(got, expected) == 0;
    failures += !pass;
    std::printf("%-4s %-66s expected=%-5s got=%s\n", pass ? "PASS" : "FAIL",
                r.description, expected, got);
  }
  return failures == 0 ? 0 : 1;
}
