// Repro: TextInputModel with a cursor inside a UTF-16 surrogate pair.
//
// Built against libc++ with -fno-exceptions, as the engine ships (see
// nix/repro/default.nix). Each row runs in a child process, since the
// failure mode is abort(). Rows use only calls the Linux embedder makes
// (fl_text_input_handler.cc): SetText/SetSelection from
// TextInput.setEditingState, BeginComposing/UpdateComposingText/SetSelection
// from GTK preedit signals, AddText from GTK commit, and GetText /
// GetCursorOffset, which it calls on every state update / surrounding query.

#include <sys/wait.h>
#include <unistd.h>

#include <cstdio>
#include <functional>
#include <string>

#include "flutter/shell/platform/common/text_input_model.h"

using flutter::TextInputModel;
using flutter::TextRange;

// U+1F600 (two UTF-16 code units), as UTF-8.
static const std::string kEmoji = "\xF0\x9F\x98\x80";

struct Row {
  const char* description;
  const char* expected;  // "ok" or "abort"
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
  if (WIFSIGNALED(status) && WTERMSIG(status) == SIGABRT) return "abort";
  if (WIFEXITED(status) && WEXITSTATUS(status) == 0) return "ok";
  return "other";
}

int main() {
  const Row rows[] = {
      {"control: cursor after the emoji, type 'a', GetText", "ok",
       [] {
         TextInputModel m;
         m.SetText(kEmoji);
         m.SetSelection(TextRange(2));
         m.AddText(std::string("a"));
         (void)m.GetText();
       }},
      {"framework sets cursor inside the pair (offset 1), GetText", "ok",
       [] {
         TextInputModel m;
         m.SetText(kEmoji);
         m.SetSelection(TextRange(1));
         (void)m.GetText();
       }},
      {"framework sets cursor inside the pair, GetCursorOffset", "abort",
       [] {
         TextInputModel m;
         m.SetText(kEmoji);
         m.SetSelection(TextRange(1));
         (void)m.GetCursorOffset();
       }},
      {"framework sets cursor inside the pair, IME commits 'a', GetText",
       "abort",
       [] {
         TextInputModel m;
         m.SetText(kEmoji);
         m.SetSelection(TextRange(1));
         m.AddText(std::string("a"));
         (void)m.GetText();
       }},
      // im_preedit_changed_cb: cursor_offset from
      // gtk_im_context_get_preedit_string is in characters, but is added to a
      // UTF-16 index. Preedit "<emoji>a" with the cursor after the emoji
      // (1 character) gives UTF-16 offset 1, inside the pair.
      {"preedit '<emoji>a', GTK cursor 1 char -> SetSelection(1), "
       "GetCursorOffset",
       "abort",
       [] {
         TextInputModel m;
         m.BeginComposing();
         m.UpdateComposingText(kEmoji + "a");
         m.SetSelection(TextRange(0 + 1));
         (void)m.GetCursorOffset();
       }},
  };

  int failures = 0;
  for (const Row& r : rows) {
    const char* got = RunInChild(r.run);
    bool pass = std::string(got) == r.expected;
    failures += !pass;
    std::printf("%-4s %-70s expected=%-5s got=%s\n", pass ? "PASS" : "FAIL",
                r.description, r.expected, got);
  }
  return failures == 0 ? 0 : 1;
}
