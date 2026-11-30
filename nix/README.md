# nix/: static analysis, LLVM IR checks and fuzzing for engine C++

A Nix flake (`../flake.nix`) that builds a real subset of the Flutter
engine's C++ without a gclient checkout, then runs static analysers,
sanitizers, libFuzzer harnesses and an LLVM IR borrow checker over it.
Findings and their triage are in [`../FINDINGS.md`](../FINDINGS.md).

## What is covered

The engine normally needs a full gclient checkout (Skia, the Dart SDK,
Abseil, ICU, ...) and GN. Neither is available here, so `engine/CMakeLists.txt`
builds the parts that only need dependencies nixpkgs has:

| component | path (`engine/src/flutter/`) | built |
|---|---|---|
| fml (Linux/POSIX parts) | `fml/` | lib + `fml_unittests` |
| common codecs, text input | `shell/platform/common/` | lib + `common_cpp_unittests` |
| C++ client wrapper (plugin API) | `shell/platform/common/client_wrapper/` | lib + `client_wrapper_unittests` |
| Linux GTK embedder | `shell/platform/linux/` (all `fl_*.cc`) | lib + `flutter_linux_codec_unittests` |

Source lists are copied from each `BUILD.gn` into `engine/sources.cmake`.
Third-party includes (`third_party/abseil-cpp`, ICU, Dart API headers) are
mapped onto nixpkgs packages by a shim include tree (`engine.nix`).

Not covered: Skia, Impeller, the Dart VM, `shell/common`, `runtime/`,
`lib/ui`, the Windows, macOS, iOS, Android and Fuchsia embedders, and all
Dart code (a later phase).

### Differences from a real engine build

These matter when reading results:

- **libstdc++, not libc++.** The engine ships with libc++. Behaviour of the
  standard library can differ: for example `std::wstring_convert` throws on
  every invalid input under libc++ but silently truncates some inputs under
  libstdc++. Crashes that depend on the library are re-checked with a small
  libc++ build (`repro/`).
- **Exceptions are on** (gcc/clang default); the engine builds with
  `-fno-exceptions`. Under the fuzzers an uncaught exception still ends the
  process, as `abort()` does in the engine.
- **`client_wrapper` is C++17**, as the app templates build it; with
  libstdc++ and C++20, `EncodableValue`'s recursive `operator<=>` does not
  compile.
- Debug runtime mode (`FLUTTER_RUNTIME_MODE=1`), so `FML_DCHECK` is live
  except in `fuzz-release`, which adds `-DNDEBUG`.

## Targets

```
nix build .#engine                subset libs + unit tests (gcc; tests run)
nix build .#engine-asan           clang ASan + UBSan (recoverable), tests built
nix build .#engine-ir             prod TUs as LLVM IR (.bc/.ll + engine.bc)

nix build .#analysis-quick        flawfinder, semgrep, shellcheck
nix build .#analysis-standard     + cppcheck, clang-tidy, gcc-warnings
nix build .#analysis-deep         + clang-analyzer, sanitizers, fuzz-run
nix build .#analysis-<tool>       one tool
nix build .#analysis-borrir       borrIR over engine-ir (experimental, no tier)
nix build .#analysis-compile-db   compile_commands.json for the tools

nix build .#fuzz                  libFuzzer harnesses, ASan + UBSan
nix build .#fuzz-release          the same with -DNDEBUG
nix build .#fuzz-seeds            replay every seed (part of flake check)
nix build .#fuzz-run              30 s per harness; crashes + repros
nix run .#fuzz -- 3600            1 h per harness into ./fuzz-work (kept)
nix run .#fuzz-release -- 3600    the same, NDEBUG build

nix build .#repro-text-input      FINDINGS.md repros (libc++, -fno-exceptions)
nix build .#repro-json-envelope
nix build .#repro-ascii-trie      (ASan)

nix flake check                   engine, analysis-quick, fuzz-seeds
nix develop                       build deps + every tool
```

Every report has `report.txt` and `count.txt`. Most also have a ranked
breakdown (`by-check.txt`, `by-rule.txt`, `by-flag.txt`, ...), which is the
useful view. **A count is the number of tool findings, not bugs.**

## Layout

```
default.nix         per-system aggregator (packages, apps, checks, devShells)
source.nix          filesets: build / code / shell (small store inputs)
engine.nix          mkEngine + variants (full, asan), third-party shim
engine/             CMakeLists.txt, sources.cmake, shims/
ir.nix              per-TU LLVM IR (-O0 -disable-O0-optnone, mem2reg)
devshell.nix
analysis/
  default.nix lib.nix composites.nix compile-db.nix
  tools/            one .nix per tool
  configs/          clang-tidy.yaml (bug-finding families only)
  rules/            semgrep-cpp.yaml (rules from bug classes found here)
  drivers/          gen-compile-db, analyzer, ir-build, borrir drivers
  selftest/         borrIR positive/negative controls
fuzz/
  default.nix       fuzz, fuzz-release, fuzz-seeds, fuzz-run, run-fuzzers
  harness/          one libFuzzer harness per target
  seeds.nix         seed corpora; json.dict
  triage.sh         bucket crash inputs by signature
repro/              standalone repros (libc++, -fno-exceptions)
```

## Fuzzing

| harness | code under test |
|---|---|
| `standard_codec` | client_wrapper `StandardMessageCodec` / `StandardMethodCodec` |
| `fl_standard_codec` | Linux `FlStandardMessageCodec` / `FlStandardMethodCodec` |
| `json_codec` | common `JsonMessageCodec` / `JsonMethodCodec`, Linux `FlJson*Codec` |
| `text_input_model` | `TextInputModel` operation sequences |
| `fml_codecs` | base32, hex, UTF-8/UTF-16, command line |

Byte 0 of each input selects a mode (see each harness's header comment).
`text_input_model` also has a "protocol" mode that only makes the calls the
shipped embedders make, so its crashes can be split into reachable and
API-contract-only.

libFuzzer runs in fork mode with `-ignore_crashes`: some crashes are found
in the first second, and would otherwise end every run. Two UBSan checks are
off in the fuzz builds (`alignment`, `nonnull-attribute`) because they fire
on almost every input; `analysis-sanitizers` keeps them on.

Triage a run:

```
nix/fuzz/triage.sh result-fuzz/bin fuzz-work/debug    # count per signature
FUZZ_TRACE=1 result-fuzz/bin/fuzz_text_input_model <crash>   # op trace
```
