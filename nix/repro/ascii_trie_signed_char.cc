// Repro: fml::AsciiTrie indexes children[128] with a plain (signed) char.
// Bytes >= 0x80 are negative on x86-64/arm64 Linux, so Add() writes and
// Query() reads before the array. Built with ASan + UBSan array-bounds
// (non-recoverable); each row runs in a child.
//
// Only the Query() read is caught. Add() computes the same negative index
// (a debug print shows ch=-61 for 0xC3) and stores a std::unique_ptr there,
// but neither ASan nor array-bounds reports it in this build: the slot lies
// 488 bytes before the node, inside a neighbouring heap node, not a redzone.
// The last row records that (expected "ok"), so the write is established
// by reading the code, not by a sanitizer.
//
// Reachability: the trie is the --trace-allowlist engine switch
// (debug/profile builds); Query() runs on trace event names while a
// timeline handler is installed.

#include <sys/wait.h>
#include <unistd.h>

#include <cstdio>
#include <functional>
#include <string>
#include <vector>

#include "flutter/fml/ascii_trie.h"

struct Row {
  const char* description;
  const char* expected;  // "ok" or "oob" (sanitizer report, abnormal exit)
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
  return "oob";
}

int main() {
  const Row rows[] = {
      {"control: ASCII allowlist, ASCII query", "ok",
       [] {
         fml::AsciiTrie t;
         t.Fill({"flutter"});
         (void)t.Query("flutter::Frame");
       }},
      {"ASCII allowlist, query with a UTF-8 byte (0xC3)", "oob",
       [] {
         fml::AsciiTrie t;
         t.Fill({"flutter"});
         (void)t.Query("\xC3\xA9vent");
       }},
      {"allowlist entry with a UTF-8 byte (0xC3): not detected", "ok",
       [] {
         fml::AsciiTrie t;
         t.Fill({"caf\xC3\xA9"});
       }},
  };
  int failures = 0;
  for (const Row& r : rows) {
    const char* got = RunInChild(r.run);
    bool pass = std::string(got) == r.expected;
    failures += !pass;
    std::printf("%-4s %-52s expected=%-4s got=%s\n", pass ? "PASS" : "FAIL",
                r.description, r.expected, got);
  }
  return failures == 0 ? 0 : 1;
}
