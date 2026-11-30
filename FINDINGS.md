# Findings: static analysis and fuzzing of a Flutter engine C++ subset

Branch `nix`, from master at 4cdd14bf40. The setup (`flake.nix`, `nix/`) is
described in [`nix/README.md`](nix/README.md). This file is the triage.

## Summary

- **Scope:** about 135 production C++ translation units of the engine that
  build without a gclient checkout:
  - `fml`;
  - `shell/platform/common` and its C++ `client_wrapper`;
  - the Linux GTK embedder.
- **Not covered:** Skia, Impeller, the Dart VM, `shell/common`, `lib/ui`,
  the Windows/macOS/mobile embedders and all Dart code.
- **Method:**
  - nine static tools (counts below; most hits are false positives);
  - the existing unit tests under ASan/UBSan;
  - five new libFuzzer harnesses, fuzzed for one hour each, in a debug
    build and an NDEBUG build.
- **No finding here is a remote attack.** Every input involved comes from one
  of:
  - the app's own Dart code or its plugins, which already run with the app's
    full privileges;
  - the local user typing through an input method;
  - developer command-line flags.
- **What the bugs are:**
  - ways to crash the app (abort, null dereference, out-of-memory);
  - two wrong-result bugs: an empty typed list that the C++ codec cannot
    decode (finding 7), and a trace allowlist that ignores the last character
    of each entry (finding 4);
  - one out-of-bounds read/write, reachable only via a developer flag.
- **Reachable without crafted input:** findings 1, 2, 4 and 7 can be reached
  by ordinary use, not only by hand-crafted bytes.
- **How likely in shipped apps (our estimate; we know of no user reports):**
  - 1 (preedit cursor): low. It needs an IME whose preedit has a non-BMP
    character before the cursor, not at the end.
  - 2 (JSON error reply): very low. A Windows app's exit handler must throw
    `PlatformException` with no message.
  - 3 (standard codec types and sizes): none in normal use, because the Dart
    codec never writes these bytes.
  - 4 (trace allowlist): developers only, with `--trace-allowlist`. The flag
    is parsed in all modes; in release it has an effect only on Android and
    Fuchsia, where the timeline stays enabled.
  - 5, 6: none observed.
  - 7 (empty typed list): low. A C++ plugin must send an empty
    `Int32List`/`Int64List`/`Float32List`/`Float64List` followed by another
    value.
- **None of these gives an attacker a new capability.** They are
  correctness and robustness bugs.

| # | Finding | Who controls the input | Realistic impact | Confidence | Known upstream? |
|---|---|---|---|---|---|
| 1 | Linux IME preedit cursor offset: characters added to a UTF-16 index | local user typing with an IME | app aborts (if a preedit contains a non-BMP character before the cursor) | reproduced at model level; **not** reproduced with a real IME | no issue found; related to #154072 |
| 2 | `JsonMethodCodec` reads JSON values without type checks; an error reply with a null message crashes | app's own Dart code (an exit handler throwing `PlatformException(code:)`) on Windows | app crash during exit request | reproduced (codec level) | no issue found |
| 3 | client_wrapper `StandardCodecSerializer` trusts decoded sizes; unchecked `std::get` in error envelope | app's own Dart code / plugins (crafted bytes) | OOM, long hang, or abort | reproduced (fuzzer) | no issue found |
| 4 | `fml::AsciiTrie` ignores the last character of each entry, and indexes `children[128]` with a signed `char` | developer (`--trace-allowlist`) | wrong trace events recorded; out-of-bounds read (and write) for non-ASCII names; release: Android and Fuchsia only | reproduced (unit test; ASan for the read) | no issue found |
| 5 | UB with no practical effect: misaligned loads in `fl_standard_message_codec`, `memcpy(NULL, …, 0)` in `fl_value` | app's own messages | none observed | reproduced (UBSan) | no |
| 6 | Latent: `string_view.data()` used as a C string in `fml/string_conversion.cc` | none today (all callers pass owning strings) | none today | by reading | no |
| 7 | client_wrapper `StandardCodecSerializer` writes no alignment for an empty typed list; readers expect it | app's C++ code / plugins (an empty `Int32List`/`Int64List`/`Float32List`/`Float64List` followed by another value) | the message does not decode, or decodes to wrong values | reproduced (unit test; 149 fuzzer inputs) | no issue found |

## Trust model used for "impact"

- **Platform channels.** Messages on a platform channel come from the app's
  own Dart isolate:
  - the framework;
  - the app's code;
  - plugins compiled into it.

  Code that can send arbitrary bytes on a channel can already call into
  native code through `dart:ffi` or a plugin. So a crash on a malformed
  message is a robustness bug, not a privilege boundary being crossed. The
  framework's own codecs never produce most of the malformed inputs below;
  where one does, that is said explicitly.
- **Text input** comes from the local user through the platform IME.
- **Engine switches** come from the developer, or from whoever launches the
  app with flags. Most are only honoured in debug/profile builds.

## Confirmed bugs

### 1. Linux: GTK preedit cursor offset is in characters, but used as a UTF-16 offset

`engine/src/flutter/shell/platform/linux/fl_text_input_handler.cc:158-167`
(`im_preedit_changed_cb`):

```cpp
gtk_im_context_get_preedit_string(self->im_context, &buf, nullptr, &cursor_offset);
if (self->text_model->composing()) {
  cursor_offset += self->text_model->composing_range().start();   // UTF-16 index
} ...
self->text_model->UpdateComposingText(buf);
self->text_model->SetSelection(flutter::TextRange(cursor_offset));
```

- **The mismatch.** GTK documents `cursor_pos` of
  `gtk_im_context_get_preedit_string` as a position "in characters" (code
  points). `TextInputModel` ranges are UTF-16 code unit indices. With a
  supplementary-plane character (for example an emoji) in the preedit before
  the cursor, the selection lands too early. It can land between the two
  halves of a surrogate pair.
- **Consequence.** The next `GetCursorOffset()` converts `text_[0, cursor)` to
  UTF-8. That prefix ends in a lone high surrogate.
  - `im_retrieve_surrounding_cb` calls `GetCursorOffset()`, and GTK IMs request
    the surrounding text often.
  - Under libc++, `std::wstring_convert::to_bytes` throws `range_error` on a
    lone surrogate. The engine builds with `-fno-exceptions`, so the throw is
    an `abort()`.
- **Repro:** `nix build .#repro-text-input` (libc++, `-fno-exceptions`).
  - Row 5 replays the calls the handler makes for preedit `"<U+1F600>a"`
    with GTK cursor 1. The result is `abort`.
  - Rows 3 and 4 are the same crash reached through a framework-set selection.
    That path is the subject of the open issue #154072.
- **Caveats:**
  - Not reproduced with a real GTK IME. It needs an input method whose preedit
    contains a non-BMP character with the cursor after it but not at the end.
    I have not identified one that does this, though emoji pickers in
    ibus/fcitx are candidates.
  - Even without the crash, the cursor is placed wrongly for such preedits.
  - With libstdc++ (this repo's CMake build) `to_bytes` returns an empty
    string instead of aborting. The crash is specific to libc++. Linux GN
    builds use Flutter's own libc++ (`use_flutter_cxx` in `BUILDCONFIG.gn`).
- **Impact:** the app aborts while the user is typing. There is no memory
  corruption.

### 2. `JsonMethodCodec` reads JSON values without checking their type

`engine/src/flutter/shell/platform/common/json_method_codec.cc`:

- `DecodeMethodCallInternal` (lines 49, 57) calls `FindMember` on the decoded
  document without `IsObject()`.
- `DecodeAndProcessResponseEnvelopeInternal` (lines 142-143) calls
  `GetString()` on elements 0 and 1 of an error envelope without `IsString()`.

What a type mismatch does depends on the build:

- `RAPIDJSON_ASSERT` is `assert()`, so a mismatch aborts when asserts are on.
- Under `NDEBUG`, rapidjson reads the wrong member of its value union:
  - `GetString()` on `null` gives a null `const char*`, which is then passed
    to `std::string`;
  - on a number it gives the number's bits as a pointer.

**The case ordinary code can hit.**

- Dart's `JSONMethodCodec.encodeErrorEnvelope` writes `[code, message,
  details]`. `message` is `null` when a method handler throws
  `PlatformException(code: 'x')` without a message (`platform_channel.dart:608`).
- The Windows embedder sends `System.requestAppExit` on the JSON
  `flutter/platform` channel with a result callback
  (`windows/platform_handler.cc:428`).
- The framework runs the app's exit handler (`didRequestAppExit` /
  `AppLifecycleListener.onExitRequested`) for that call.
- If that handler throws a message-less `PlatformException`, the reply
  reaches line 143 with a `null` message.

**Repro:** `nix build .#repro-json-envelope` builds the two real codec TUs
with libc++ and `-fno-exceptions`, with asserts and with `-DNDEBUG`.

| input | asserts | NDEBUG |
|---|---|---|
| `["code","msg",null]` (control) | ok | ok |
| `["x",null,null]` (PlatformException without message) | abort | SIGSEGV |
| `[1,"m",null]` (non-string code; crafted) | abort | SIGSEGV |
| `[1]` as a method call (crafted) | abort | ok for this input; the NDEBUG fuzzer reached SEGVs with others |

**Caveats:**

- Not run on Windows or in a real app.
- Shipped engines define `NDEBUG`: in GN, `is_debug=false` applies
  `//build/config:release`. So the NDEBUG column is the shipped behaviour.
- Windows uses the MSVC standard library, not libc++. The repro used
  libc++. With MSVC, `std::string(nullptr)` is also undefined; I expect a
  crash but did not test it.
- Throwing `PlatformException` from an exit handler is unusual app code.
- The SIGSEGV for a `null` message is a null dereference.
- A numeric code makes rapidjson read from an address the message chose.
  With a null terminator nearby, the bytes become the error code string the
  app's own result handler receives. That is a read of the app's own memory,
  driven by the app's own code, so I do not count it as a security issue.

**Impact:** the app crashes while handling an exit request (Windows).

### 3. client_wrapper `StandardCodecSerializer` trusts decoded sizes and types

`engine/src/flutter/shell/platform/common/client_wrapper/standard_codec.cc`
(used by Windows embedder channels and by C++ plugins on Windows and Linux).

- **Decoded sizes are trusted (lines 189, 204 and 264).**
  - `ReadValueOfType` takes a length from `ReadSize` and calls
    `resize(size)` / `reserve(length)` on it before checking it against the
    bytes left in the message.
  - Lines 189 (string), 204 (list) and 264 (`ReadVector`) are the
    allocations.
  - A few bytes can ask for up to 2^32 elements: the fuzzer logged mallocs of
    up to ~240 GB.
  - Under `-fno-exceptions` a failed allocation aborts.
  - A huge list or map count that does fit in memory loops up to 2^32 times
    over an exhausted stream. Each read fails, so this is a hang of minutes,
    not corruption.
  - Reads stay bounded (`ByteBufferStreamReader` checks), so this is not an
    out-of-bounds read.
- **Unchecked `std::get` in the error envelope (lines 455, 457 and 459).**
  `DecodeAndProcessResponseEnvelopeInternal` calls `std::get<std::string>` on
  the error code and message without checking the variant type.
  - A wrong type throws `bad_variant_access`, which is `abort()` in the
    engine.
  - The static analyzer reported the same lines (`alpha.core.StdVariant`).
  - The Dart `StandardMethodCodec` always writes a string code and handles a
    null message, so only crafted bytes reach this.
- **Repro:** `nix build .#fuzz-run`, or `nix run .#fuzz -- 3600` then
  `nix/fuzz/triage.sh`. The buckets are in [Fuzzing](#fuzzing).
- **Impact:** a plugin, or the app's own Dart code, sending a malformed
  standard-codec message can crash or hang the app. No memory corruption was
  seen in 1 h of fuzzing under ASan.

### 4. `fml::AsciiTrie`: the last character of each entry is ignored; signed `char` index

`engine/src/flutter/fml/ascii_trie.cc` (`Add`, `Query`).

- **Wrong result.** `Add` creates no node for the last character of an
  entry, and `Query` returns true when the next child is missing.
  - `{"foo"}` matches `"fob"` and `"fox.bar"`.
  - `{"a"}` matches nothing, not even `"a"`.
  - I found this while writing the fix for the index bug below. No tool
    reported it.
- **Signed index.** A byte >= 0x80 becomes a negative index into
  `children[128]`: `Query` reads before the array, and `Add` writes there.
  - The `FML_DCHECK` only checks the upper bound.
  - A `NOLINT` already suppresses the analyzer warning at this line.
- **Reachability.**
  - The trie is the `--trace-allowlist` engine switch: `shell/common/switches.cc:332`
    stores it, and `shell.cc:126` passes it to `fml::tracing::TraceSetAllowlist`.
  - It is queried for every trace event label.
- **Repro:**
  - `nix build .#repro-ascii-trie` (ASan). A query containing `0xC3` reports
    an ASan SEGV (wild read) at `ascii_trie.cc:45`.
  - The negative-index write in `Add` lands inside the previous `unique_ptr`
    slot of the parent node, so neither ASan nor `-fsanitize=array-bounds`
    reports it. It is confirmed by reading only.
  - The wrong result is the unit test on the fix branch (below).
- **Impact:** with `--trace-allowlist`, the wrong trace events are recorded.
  The out-of-bounds access needs a developer-chosen flag with non-ASCII text,
  The flag is parsed in every build mode (`switches.cc:331-334` has no
  `!FLUTTER_RELEASE` guard, unlike `--trace-skia-allowlist`). In release,
  `TraceSetAllowlist` is a no-op except on Android and Fuchsia
  (`fml/trace_event.h:66`, `FLUTTER_TIMELINE_ENABLED`).

### 5. UB without practical effect

- **Misaligned loads.** `shell/platform/linux/fl_standard_message_codec.cc:165,181`
  load `int32_t`/`int64_t` from unaligned positions in the message
  (`reinterpret_cast<const int32_t*>(...)[0]`). UBSan reports this in the
  existing unit tests. It is harmless on x86-64 and arm64; `memcpy` would be
  the clean fix. Bounds are checked before the load.
- **`memcpy` with a null pointer.** `shell/platform/linux/fl_value.cc:298,315,325,335,345`
  call `memcpy(dst, NULL, 0)` for empty typed lists. This is UB by the
  letter of C, and harmless in practice.
- **The same in client_wrapper.** `StandardCodecSerializer::ReadVector`
  (`client_wrapper/standard_codec.cc:269`) calls `ReadBytes(vector.data(), 0)`
  for an empty list, and `ByteBufferStreamReader::ReadBytes`
  (`byte_buffer_streams.h:43`) calls `memcpy(buffer, …, 0)` with a null
  `buffer`. UBSan reports it in the #9 tests, before and after that fix.
  Not fixed in #9 on purpose: it is a different file and bug class. A
  follow-up would return early in `ReadBytes` when `length == 0`.

### 6. Latent: `string_view::data()` used as a C string

`fml/string_conversion.cc:39,44`: `Utf16ToUtf8(std::u16string_view)` and
`Utf8ToUtf16(std::string_view)` pass `string.data()` to `wstring_convert`,
which takes it as NUL-terminated.

- Every current caller passes a `std::string`/`std::u16string`, so there is
  no over-read today. A future caller passing a substring view would over-read.
- An embedded U+0000 truncates the converted text, which is a functional
  difference only.
- `fml/command_line.cc:41` (`HasOption`) has the same pattern.

### 7. client_wrapper `StandardCodecSerializer`: no alignment for an empty typed list

`engine/src/flutter/shell/platform/common/client_wrapper/standard_codec.cc`,
`WriteVector`:

- **The bug.** `WriteVector` returns for `count == 0` before
  `WriteAlignment`. Every reader always aligns: the C++ `ReadVector`, Dart's
  `ReadBuffer`, Java and Objective-C. The writers in Dart, Java, Objective-C
  (`FlutterStandardCodec.mm:307`) and the Linux `fl_standard_message_codec`
  also always align. The C++ writer is the only one that does not.
- **Effect.** An empty `Int32List`, `Int64List`, `Float32List` or `Float64List`
  followed by another value, at an unaligned offset, does not decode. The
  reader skips up to 7 bytes of the next value. For example, the C++ codec
  cannot decode its own encoding of `[Float64List(0), "abc"]`.
- **Found by** the fuzz harness's round-trip check (`encode(decode(x))` must
  be stable). All 149 mismatching inputs, debug and release, round-trip once
  the fix is applied.
- **Caveats:** the Dart side is checked by reading `serialization.dart` only.
  I have not run C++-to-Dart in an app.
- **Impact:** wrong data or a decode error for a C++ plugin (Windows, or
  C++ plugins on Linux) that sends an empty typed list with other values.
  There is no memory-safety effect: reads stay bounded.

## Minor and code-quality items

- **Missing return after a covered `switch`** (gcc `-Wreturn-type`), the class
  of the open issue #184486, at new sites:
  - `fml/cpu_affinity.cc:86`;
  - `shell/platform/linux/fl_value.cc:590`;
  - `shell/platform/linux/fl_view.cc:137`.

  All three switch over every enum value. They are UB only for out-of-range
  enum values.
- **`client_wrapper/include/flutter/event_channel.h:95`** streams
  `error->error_details`, a `std::unique_ptr`, so the log prints an address
  instead of the details.
- **The build needs `-include climits` under libstdc++:**
  `fml/message_loop_task_queues.cc` uses `ULONG_MAX` without including
  `<climits>`. It works under libc++ because libc++ pulls `<climits>` in
  transitively. This is portability only.
- **Same class as finding 2, in the Windows embedder (by reading; not
  fixed).** The framework's own Dart code always sends the right types here,
  so none is reachable in normal use:
  - `windows/text_input_plugin.cc:242,253`: `args[0]` with no `IsArray()`
    check, and `GetInt()` with only an `IsNull()` check;
  - `windows/platform_handler.cc:462`: `FindMember` on `arguments` with no
    `IsObject()` check (the `exit_code` itself is checked with `IsInt()`);
  - `windows/keyboard_key_channel_handler.cc:161`:
    `(*decoded)[kHandledKey].GetBool()` on the framework reply, with no
    object, member or type check.

## Fix branches

Draft PRs on the fork, for review. Each is based on upstream master
dd0b234154, with two commits: a table-driven unit test that fails, then the
fix. None contains `nix/` or this file. The older single-commit PRs #1-5 are
closed.

| Finding | Branch | Draft PR | Found by |
|---|---|---|---|
| 2 | `json-method-codec-types` | randomizedcoder/flutter#6 | libFuzzer + ASan |
| 4 | `ascii-trie-match` | randomizedcoder/flutter#7 | ASan (signed index); the new unit test (last character) |
| 3 (the `std::get` part) | `standard-codec-error-types` | randomizedcoder/flutter#8 | libFuzzer; clang analyzer |
| 7 | `standard-codec-empty-list-alignment` | randomizedcoder/flutter#9 | libFuzzer round-trip check |
| 1 | `linux-preedit-cursor` | randomizedcoder/flutter#10 | code review (no tool) |

The tests were built and run as stand-alone binaries with nixpkgs gtest, not
with GN. The Linux handler test ran under Xvfb. In that local setup the
existing `FlTextInputHandlerTest.SetMarkedTextRect` segfaults with or without
the fix, so it was excluded. The other 28 tests pass. Finding 3's
size-before-allocation part needs a reader API change and has no branch.

## Already known (deduplicated)

| Issue | State | Relation to this run |
|---|---|---|
| #154072 emoji input crashes TextField on desktop | open | Same crash mechanism as finding 1 when the framework sets the selection mid-pair (repro rows 3-4). Finding 1 is a separate trigger inside the Linux embedder. |
| #190046 `DeleteSurrounding` splits surrogate pairs (Linux) | closed | The fuzzer's `DeleteSurrounding` paths did not reproduce it on master. |
| #184476 readlink error handling | closed | Fixed on master; both call sites check `-1`. semgrep rule kept. |
| #184486 missing default returns | open | gcc finds three more sites of the same class (above). |
| #184488 unchecked malloc in Fuchsia zircon_ffi | open | Outside this subset. |
| #184548 Windows `LoadLibrary` search flags | open | flawfinder's `native_library_win.cc:19` hit is this issue. |

## Tool results

Counts are tool findings, not bugs. Triage of each tool:

| Tool | Findings | Triage |
|---|---|---|
| flawfinder | 35 | No bugs. `getenv`/`atoi` in `engine_switches.cc`: debug only, value capped at 50. Fixed `char[]` buffers. `LoadLibrary` is #184548. |
| semgrep (7 custom rules) | 30 | Points at findings 2, 3 and 6. The rules were written from the bug classes found here, so these hits confirm those classes rather than discover new ones. |
| shellcheck (`bin/`, engine `tools/`, `ci/`) | 35 | No bugs. Intentional `exit $?`, zsh code in a bash-checked file, arrays inside `=~`, `mkdir -m -p`, `FIND=find`. |
| cppcheck | 1192 | Almost all style on GObject code. `dangerousTypeCast`/`cstyleCast` are the `G_OBJECT()` macros; `uninitMemberVarNoCtor` is instance structs that `g_object_new` zero-fills. Errors/warnings were read one by one. The `openat` "leak" in `file_posix.cc` is wrapped in `UniqueFD`. The `parse_locale` "leak" in `fl_engine.cc:172` is latent: the caller always passes `&language`. `message_loop_task_queues.cc:126` is a `Peek` that pops by design. |
| clang-tidy (bugprone, cert, concurrency, …) | 225 | `narrowing-conversions` (143) and `implicit-widening` (31) are noise. `ref_ptr` self-assignment is handled. 0 compile errors, compared with 3,380 on the earlier `rainy-days` attempt. |
| gcc wide warnings | 575 | `unused-parameter` 175, `sign-conversion` 150, `conversion` 88, `cast-align` 55 (GObject struct casts). Useful: the three `-Wreturn-type` sites above. `BasicTaskRunner`'s non-virtual destructor is safe: the object is created with `make_shared<Derived>`. |
| clang static analyzer (+ alpha checkers) | 21 | 12 are in rapidjson and 2 in libstdc++ headers. The 7 in-tree hits are `standard_codec.cc:457,459` (finding 3) and 5 false positives (`find()` results checked against `end()` or guarded by the caller: `concurrent_message_loop.cc:145`, `shared_thread_merger.cc:58`, `fl_key_embedder_responder.cc:224,233`, `text_range.h:89`). |
| unit tests under ASan + UBSan | 13 locations | All 949 tests pass. The locations are finding 5, plus one LSan report from a death test (`ref_counted_unittest.cc:630`, test only). |
| borrIR (LLVM IR borrow checker, experimental) | 741 | 114/135 TUs parsed. Nothing confirmed. borrIR models `malloc`/`free` and `noalias`; it does not model C++ ownership (`unique_ptr`, `make_unique`) or GObject ownership. Its "owned heap leak" (E0007) hits are strings stored into struct fields and freed in finalizers (`fl_value.cc:280`, `fl_dart_project.cc:68`, …). Its "write through readonly" (E0004, 522) and "mutable aliasing" (E0003) hits are mostly in libstdc++ inlines. The one in-tree E0003 at `ascii_trie.cc:45` is on the same line as finding 4, but borrIR's reason (aliasing) is not the bug. |

## Fuzzing

Five libFuzzer harnesses (`nix/fuzz/harness/`), 1 hour each, ASan + UBSan,
in a debug build and a release (`NDEBUG`) build. Crashes were bucketed with
`nix/fuzz/triage.sh` (replay each input, group by message and top in-tree
frame).

| Harness | Build | Executions | oom / timeout / crash | Buckets |
|---|---|---|---|---|
| standard_codec | debug | 9662 (stalled after 428 s, a tooling deadlock) | 39 / 26 / 28 | finding 3, finding 7 |
| standard_codec | release | 69378 | 396 / 152 / 186 | finding 3, finding 7 |
| fl_standard_codec | debug / release | 29.3M / 29.8M | 0 / 0 / 0 | none |
| json_codec | debug / release | 28.1M / 33.4M | 9457 / 8396 crashes | finding 2 only |
| text_input_model | debug / release | 18.9M / 16.1M | 12008 / 11936 crashes | see below |
| fml_codecs | debug / release | 48.8M / 57.7M | 0 / 0 / 0 | none |

- **json_codec:** a rapidjson `IsObject()` / `IsString()` assert (debug).
  Under `NDEBUG`: UB at `document.h:1277`, SEGV at `document.h:2111`. All are
  finding 2.
- **standard_codec:** `bad_variant_access` at `standard_codec.cc:455-459`
  (finding 3); huge allocations at `standard_codec.cc:189/204/264` (finding 3,
  the oom and timeout counts); round-trip mismatches (finding 7).
- **text_input_model.** The harness has four modes (`wellformed`/`raw` text ×
  `protocol`/`any` calls; see the harness header). `protocol` makes only the
  calls the shipped embedders make. `any` calls every public method in any
  state.
  - Almost all crashes are in `any` mode. They are selection or composing
    ranges past the end of the text after `Backspace`, `Delete`,
    `MoveCursorBack/Forward`, `CommitComposing` or `UpdateComposingText` in
    states no shipped embedder reaches (only the GLFW example embedder calls
    the first four). These are API-contract gaps, not app bugs.
  - Check: every `any` input (21,622) was replayed with the mode bit forced to
    `protocol`. 633 still fail, in exactly two buckets, the same two the
    fuzzer found in `protocol` mode directly:
    1. **`range_error` in `fml::Utf16ToUtf8` (137, well-formed text).** An
       offset set by `SetText` lands inside a surrogate pair, the next insert
       splits the pair, and `GetText()` aborts. Same class as finding 1 and
       #154072 (offsets from the framework). Not new.
    2. **`out_of_range` in `TextInputModel::DeleteSurrounding`
       (`text_input_model.cc:215`, 496, raw text only).** With a lone low
       surrogate just before the cursor at the start of the text, the
       backward step of 2 wraps `start` below 0 (`__n` = `SIZE_MAX-1`). It
       needs a lone surrogate in the text. By reading only: Linux converts
       all text from UTF-8, and the Windows keyboard_manager pairs
       surrogates before `AddText`, so no shipped embedder produces one. Not
       fixed. Related to, but not the same as, #190046.
- **fl_standard_codec, fml_codecs:** no crash, timeout or oom.

## Coverage and limits

- **Built:** 135/135 production TUs. The compile database has correct
  include paths, so tool results reflect the code rather than missing headers.
- **The build differs from the shipped engine:**
  - libstdc++ instead of libc++;
  - exceptions on;
  - `client_wrapper` as C++17;
  - debug runtime mode.

  Anything that depends on the standard library was re-checked with a small
  libc++ `-fno-exceptions` build (`nix/repro/`). The text-input crash *only*
  happens with libc++.
- **The engine-wide LLVM IR link fails:** `BinaryMessengerImpl`'s vtable is
  defined twice in the subset. Per-TU IR is complete, and borrIR runs per TU.
- **Not analysed:** Skia, Impeller, the Dart VM and `runtime/`, `shell/common`,
  `lib/ui`, the Windows/macOS/iOS/Android/Fuchsia embedders (the Windows
  findings above are in shared `common/` code), and all Dart code (a later
  phase).
- **Fuzzing limits:** one hour per harness is short. The harnesses cover
  decoding and the text model, not the GTK signal handlers themselves.

## Reproducing

```
nix build .#repro-text-input .#repro-json-envelope .#repro-ascii-trie
nix build .#analysis-deep           # every tool + 30 s fuzz smoke
nix run .#fuzz -- 3600              # 1 h per harness into ./fuzz-work
nix/fuzz/triage.sh result-fuzz/bin fuzz-work/debug
```
