# Status: Flutter engine C++ static analysis, fuzzing and fixes

Date: 2026-11-30. Branch `nix` (local, not pushed). Details: [FINDINGS.md](FINDINGS.md), setup: [nix/README.md](nix/README.md).

## 1. What we did

1. Added a Nix flake (`flake.nix`, `nix/`) that builds a part of the engine C++ without a gclient checkout. The dependencies come from nixpkgs.
2. Ran nine static analysis tools on that code.
3. Ran the existing unit tests under ASan and UBSan.
4. Wrote five new libFuzzer harnesses. The engine had none. Each ran for 1 hour, in a debug build and in a release (`NDEBUG`) build.
5. Read every high-signal result and checked it against the code. For each real bug, wrote a small repro.
6. For five bugs, made one branch each with two commits: a table-driven test that fails, then the fix. Opened them as draft PRs on the fork, not upstream.

## 2. Scope

| Built and analysed | Not analysed |
|---|---|
| `fml` | Skia, Impeller |
| `shell/platform/common` (codecs, text input model) | Dart VM, `runtime/`, `shell/common`, `lib/ui` |
| `shell/platform/common/client_wrapper` | Windows, macOS, iOS, Android and Fuchsia embedders |
| Linux GTK embedder (`shell/platform/linux`) | All Dart code (later phase) |

135 of 135 production translation units compile. Include paths are correct: clang-tidy reports 0 compile errors, where the earlier `rainy-days` attempt reported 3,380.

The build is not the same as the shipped engine: it uses libstdc++, exceptions are on, and it builds in debug mode. Bugs that depend on the standard library were checked again with libc++ and `-fno-exceptions` (`nix/repro/`).

## 3. Static analysis results

The numbers are tool findings, not bugs.

| Tool | Findings | Real bugs from it |
|---|---|---|
| flawfinder | 35 | 0 (`LoadLibrary` is the known #184548) |
| semgrep, 7 custom rules | 30 | Confirms findings 2, 3, 6 (the rules were written after them) |
| shellcheck | 35 | 0 |
| cppcheck | 1192 | 0; almost all are style warnings on GObject code |
| clang-tidy | 225 | 0; mostly narrowing-conversion noise |
| gcc wide warnings | 575 | 3 new missing-return sites (same class as #184486) |
| clang static analyzer | 21 | `standard_codec.cc:457,459` (finding 3) |
| unit tests under ASan + UBSan | 949 tests pass; 13 UB locations | Finding 5 (no practical effect) |
| borrIR (LLVM IR, experimental) | 741 | 0; it does not model C++ or GObject ownership |

## 4. Fuzzing results

| Harness | Build | Executions | oom / timeout / crash |
|---|---|---|---|
| standard_codec | debug | 9662 (stalled after 428 s, a tooling deadlock) | 39 / 26 / 28 |
| standard_codec | release | 69378 | 396 / 152 / 186 |
| fl_standard_codec | debug / release | 29.3M / 29.8M | 0 / 0 / 0 |
| json_codec | debug / release | 28.1M / 33.4M | 0 / 0 / 9457, 0 / 0 / 8396 |
| text_input_model | debug / release | 18.9M / 16.1M | 0 / 0 / 12008, 0 / 0 / 11936 |
| fml_codecs | debug / release | 48.8M / 57.7M | 0 / 0 / 0 |

Crash buckets (from `nix/fuzz/triage.sh`):

- **json_codec:** a rapidjson `IsObject()` / `IsString()` assert (debug). Under `NDEBUG`: UB at `document.h:1277`, SEGV at `document.h:2111`. All are finding 2.
- **standard_codec:**
  - `bad_variant_access` at `standard_codec.cc:455-459` (finding 3);
  - huge allocations at `standard_codec.cc:189/204/264` (finding 3);
  - round-trip mismatches (finding 7).
- **text_input_model:** almost all crashes are in the harness's "any method in any state" mode (API-contract gaps; no shipped embedder makes those calls). All 21,622 such inputs were replayed in "protocol" mode (only the calls the shipped embedders make). 633 still fail, in two buckets:
  - `range_error` in `Utf16ToUtf8`: an offset inside a surrogate pair splits it. Same class as finding 1 / #154072. Not new.
  - `out_of_range` in `DeleteSurrounding` (`text_input_model.cc:215`): `start` wraps below 0 when a lone low surrogate is just before the cursor at the start of the text. Needs a lone surrogate, which no shipped embedder produces (by reading). Not fixed.

## 5. Findings

No finding is a security vulnerability. No finding is a remote attack. The inputs come from:
- the app's own Dart code or plugins, which already run with the app's full privileges;
- the local user typing;
- developer flags.

Flutter is widely deployed. But we know of no user report of any of these bugs, so the column "How likely in a shipped app" is our estimate, not a measurement.

| # | Finding | Input comes from | Effect | How likely in a shipped app | Status |
|---|---|---|---|---|---|
| 1 | Linux preedit cursor: GTK character offset used as a UTF-16 index | local user with an IME | wrong cursor position; with Flutter's libc++ (used on Linux), abort | low: needs an IME whose preedit has an emoji (or other non-BMP character) before the cursor, not at the end. Not seen with a real IME | fix in draft PR #10 |
| 2 | `JsonMethodCodec` does not check JSON types | app's Dart code (Windows exit handler) | crash during an exit request | very low: the app's exit handler must throw `PlatformException` with no message. Tested with libc++ only, not with the MSVC library that Windows uses | fix in draft PR #6 |
| 3 | `StandardMethodCodec`: `std::get` without a type check; decoded sizes trusted | crafted bytes only | abort, OOM, long hang | none in normal use: the Dart codec never writes these bytes | `std::get` part: fix in draft PR #8; sizes: not fixed |
| 4 | `AsciiTrie` ignores the last character of each entry; signed `char` index | developer flag `--trace-allowlist` | wrong trace events; out-of-bounds read for non-ASCII flag text | developers only: the flag is parsed in all modes, but in release it has an effect only on Android and Fuchsia. A developer who uses it can see wrong filtering. The out-of-bounds read needs non-ASCII text in the flag | fix in draft PR #7 |
| 5 | Misaligned loads, `memcpy(NULL, …, 0)` | app's own messages | none seen | none observed | not fixed (UB only) |
| 6 | `string_view.data()` used as a C string | no caller today | none today | none today | not fixed (latent) |
| 7 | C++ codec writes no alignment for an empty typed list | app's C++ code / plugins | the receiver reads wrong values or fails to decode | low: a C++ plugin (Windows/Linux) must send an empty `Int32List`/`Int64List`/`Float32List`/`Float64List` followed by another value | fix in draft PR #9 |

In short: these are correctness and robustness bugs. Findings 1, 4 and 7 can give wrong results in normal use, but only in narrow cases. Findings 2 and 3 are crashes from bad input that normal Flutter code rarely or never sends. Nothing here gives an attacker a new capability.

Build facts (checked in GN):
- Shipped engines define `NDEBUG` (`is_debug=false` applies `//build/config:release`).
- Linux, Android, macOS and iOS builds use Flutter's own libc++ (`use_flutter_cxx`). Windows uses the MSVC library, with `_HAS_EXCEPTIONS=0`.

Known upstream issues were checked so they are not reported twice: #184476 (fixed), #184486, #184488, #184548, #154072, #190046.

## 6. Draft PRs (fork only)

All are based on upstream master `dd0b234154`. Each has two commits: commit 1 adds the test (it fails), commit 2 adds the fix (the test passes).

| PR | Found by | Before the fix | After the fix |
|---|---|---|---|
| [#6](https://github.com/randomizedcoder/flutter/pull/6) JSON types | libFuzzer + ASan | 2 tests abort | 8 pass |
| [#7](https://github.com/randomizedcoder/flutter/pull/7) AsciiTrie | ASan (the test found the second bug) | 4 rows fail, then ASan | 5 pass |
| [#8](https://github.com/randomizedcoder/flutter/pull/8) std error types | libFuzzer + clang analyzer | test aborts | 9 pass |
| [#9](https://github.com/randomizedcoder/flutter/pull/9) empty list alignment | libFuzzer round-trip check | 5 rows fail | 23 pass |
| [#10](https://github.com/randomizedcoder/flutter/pull/10) preedit cursor | code review (no tool) | 4 rows fail | 29 pass |

The old single-commit PRs #1-5 are closed with "Replaced by #N".

## 7. Limits

- The tests ran as standalone binaries (nixpkgs gtest, Xvfb for Linux). They did not run with GN or upstream CI.
- `FlTextInputHandlerTest.SetMarkedTextRect` crashes in the local setup, with or without the fix, so it was left out.
- Finding 1 is not reproduced with a real GTK input method.
- Finding 7: the Dart side was checked by reading the code only.
- Same class as finding 2, by reading only: three Windows embedder sites (`text_input_plugin.cc:253`, `platform_handler.cc:462`, `keyboard_key_channel_handler.cc:161`). The framework always sends the right types there. Not fixed.
- Fuzzing ran for 1 hour per harness. The harnesses do not drive the GTK signal handlers.

## 8. Next steps

1. Done: text_input_model triage, FINDINGS.md fuzzing section, 60 s replay timeout in `nix/fuzz/triage.sh`.
2. Commit the `nix` branch locally (no push).
3. The user reviews PRs #6-10. For each one: file an upstream issue, put its number in place of `#TODO`, then check the template boxes.
4. Later: decide on a fix for the size checks in finding 3. Then the Dart phase.
