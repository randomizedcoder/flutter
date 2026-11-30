# libFuzzer harnesses for the engine subset's untrusted-input parsers.
#
#   fuzz        engine subset built with clang + ASan + UBSan + fuzzer
#               coverage, one binary per harness (CMake FLUTTER_FUZZERS),
#               seed corpora, dictionaries and bin/run-fuzzers. Runs nothing.
#               Asserts on: FML_DCHECK and RAPIDJSON_ASSERT fire, as in a
#               debug engine.
#   fuzz-release  the same with -DNDEBUG, as in release engine builds:
#               asserts compile out, so it shows what an input really does
#               when nothing stops it early. fuzz-run replays every crash
#               input through both.
#   fuzz-seeds  replay every seed once (a cheap `nix flake check` gate that
#               the harnesses link and the seeds do not crash)
#   fuzz-run    bounded run (runSeconds per harness); collects crash inputs
#               and a symbolised repro for each. Never fails on a crash: the
#               crashes are the report.
#
# Harnesses (harness/*.cc) link the same static libraries as the unit
# tests, so they exercise the production code unchanged.
#
# libFuzzer runs in fork mode with -ignore_crashes/-ignore_ooms: one known
# out-of-memory input (FINDINGS.md) would otherwise end every run in its
# first seconds. Every crash and OOM input is still saved.
#
{
  pkgs,
  lib,
  engine,
}:

let
  harnesses = [
    "standard_codec"
    "fl_standard_codec"
    "json_codec"
    "text_input_model"
    "fml_codecs"
  ];

  dicts = {
    json_codec = ./json.dict;
  };

  seeds = import ./seeds.nix { inherit lib; };

  runSeconds = 30;

  symbolizer = "${lib.getBin pkgs.llvm}/bin/llvm-symbolizer";

  # UBSan is fatal so undefined behaviour becomes a crash input. Two checks
  # are off because each fires on nearly every input and would hide
  # everything else (both are in FINDINGS.md; analysis-sanitizers keeps
  # them on):
  #   alignment          the Linux codec's unaligned typed-list loads
  #   nonnull-attribute  memcpy(NULL, src, 0) for every empty list/string
  fuzzCflags = lib.concatStringsSep " " [
    "-g -O1"
    engine.sanitizeFlags
    "-fno-sanitize-recover=undefined"
    "-fno-sanitize=alignment,nonnull-attribute"
    "-fsanitize=fuzzer-no-link"
  ];

  dictFlag = name: lib.optionalString (dicts ? ${name}) "-dict=$root/share/${name}.dict";

  writeSeeds =
    name:
    lib.concatImapStringsSep "\n" (
      i: s: "printf ${lib.escapeShellArg s} > $out/corpus/${name}/seed-${toString i}"
    ) seeds.${name};

  runFuzzers = pkgs.writeShellApplication {
    name = "run-fuzzers";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.findutils
    ];
    text = ''
      # usage: run-fuzzers [SECONDS]
      #   FUZZ_WORKDIR  corpus + crashes (default ./fuzz-work; kept between runs)
      #   FUZZ_ONLY     space-separated harness names (default: all)
      #   FUZZ_JOBS     harnesses run in parallel (default: all of them)
      #   FUZZ_FORKS    libFuzzer -fork workers per harness (default 1)
      root="$(cd "$(dirname "$0")/.." && pwd)"
      seconds="''${1:-''${FUZZ_TIME:-60}}"
      workdir="''${FUZZ_WORKDIR:-$PWD/fuzz-work}"
      only="''${FUZZ_ONLY:-${lib.concatStringsSep " " harnesses}}"
      jobs="''${FUZZ_JOBS:-${toString (lib.length harnesses)}}"
      forks="''${FUZZ_FORKS:-1}"

      export ASAN_SYMBOLIZER_PATH="${symbolizer}"
      export ASAN_OPTIONS="''${ASAN_OPTIONS:-abort_on_error=0:symbolize=1:detect_leaks=1}"
      export UBSAN_OPTIONS="''${UBSAN_OPTIONS:-print_stacktrace=1:symbolize=1}"

      echo "fuzzing $only for ''${seconds}s each, $jobs at a time, $forks fork(s); workdir=$workdir"

      run_one() {
        name="$1"
        dict=""
        case "$name" in
          ${lib.concatMapStringsSep "\n          " (n: "${n}) dict=\"${dictFlag n}\" ;;") (
            lib.attrNames dicts
          )}
        esac
        mkdir -p "$workdir/$name/corpus" "$workdir/$name/crashes"
        # shellcheck disable=SC2086
        "$root/bin/fuzz_$name" \
          -fork="$forks" -ignore_crashes=1 -ignore_ooms=1 -ignore_timeouts=1 \
          -max_total_time="$seconds" \
          -timeout=10 \
          -rss_limit_mb=2048 \
          -max_len=65536 \
          $dict \
          -artifact_prefix="$workdir/$name/crashes/" \
          -print_final_stats=1 \
          "$workdir/$name/corpus" "$root/corpus/$name" \
          > "$workdir/$name.log" 2>&1 || true
        n=$(find "$workdir/$name/crashes" -type f | wc -l)
        echo "  $name: $n crash/oom/timeout input(s), log $workdir/$name.log"
      }

      running=0
      for name in $only; do
        run_one "$name" &
        running=$((running + 1))
        if [ "$running" -ge "$jobs" ]; then
          wait -n
          running=$((running - 1))
        fi
      done
      wait
    '';
  };

  mkFuzz =
    {
      pname,
      extraCflags ? "",
    }:
    engine.mkEngine {
      inherit pname;
      stdenv = pkgs.clangStdenv;
      cflags = "${fuzzCflags} ${extraCflags}";
      ldflags = engine.sanitizeFlags;
      tests = false;
      extraCmakeFlags = [
        "-DFLUTTER_FUZZERS=ON"
        "-DFUZZ_HARNESSES=${lib.concatStringsSep ";" harnesses}"
      ];

      hardeningDisable = [ "all" ];
      dontStrip = true;

      installPhase = ''
        mkdir -p $out/bin $out/share $out/corpus
        cp fuzz_* $out/bin/
        install -m755 ${lib.getExe runFuzzers} $out/bin/run-fuzzers
        ${lib.concatMapStringsSep "\n" (n: "cp ${dicts.${n}} $out/share/${n}.dict") (lib.attrNames dicts)}
        ${lib.concatMapStringsSep "\n" (n: ''
          mkdir -p $out/corpus/${n}
          ${writeSeeds n}
        '') harnesses}
      '';

      dontFixup = true;
    };

  fuzz = mkFuzz { pname = "flutter-fuzzers"; };
  fuzz-release = mkFuzz {
    pname = "flutter-fuzzers-release";
    extraCflags = "-DNDEBUG";
  };

  fuzzEnv = ''
    export ASAN_SYMBOLIZER_PATH="${symbolizer}"
    export ASAN_OPTIONS="abort_on_error=0:symbolize=1:detect_leaks=1"
    export UBSAN_OPTIONS="print_stacktrace=1:symbolize=1"
  '';

  fuzz-seeds = pkgs.runCommand "flutter-fuzz-seeds" { } ''
    ${fuzzEnv}
    mkdir -p $out
    for name in ${lib.concatStringsSep " " harnesses}; do
      echo "replaying seeds: $name"
      ${fuzz}/bin/fuzz_$name -timeout=10 ${fuzz}/corpus/$name/* > $out/$name.log 2>&1 \
        || { cat $out/$name.log; exit 1; }
    done
  '';

  fuzz-run = pkgs.runCommand "flutter-fuzz-run" { } ''
    ${fuzzEnv}
    export FUZZ_WORKDIR=$PWD/work
    ${fuzz}/bin/run-fuzzers ${toString runSeconds}

    mkdir -p $out
    total=0
    {
      echo "=== libFuzzer run (${toString runSeconds}s per harness, fork mode) ==="
      for name in ${lib.concatStringsSep " " harnesses}; do
        cp work/$name.log $out/$name.log
        n=$(find work/$name/crashes -type f | wc -l)
        total=$((total + n))
        printf '  %-18s %s crash/oom/timeout input(s), %s corpus entries\n' \
          "$name" "$n" "$(find work/$name/corpus -type f | wc -l)"
        grep -E '^stat::(number_of_executed_units|peak_rss_mb)' work/$name.log \
          | sed 's/^/      /' || true
        if [ "$n" -gt 0 ]; then
          mkdir -p $out/crashes/$name
          cp work/$name/crashes/* $out/crashes/$name/
          for f in $(find work/$name/crashes -type f | sort | head -5); do
            ${fuzz}/bin/fuzz_$name -rss_limit_mb=2048 "$f" \
              > "$out/crashes/$name/$(basename "$f").repro.txt" 2>&1 || true
            ${fuzz-release}/bin/fuzz_$name -rss_limit_mb=2048 "$f" \
              > "$out/crashes/$name/$(basename "$f").repro-release.txt" 2>&1 || true
          done
        fi
      done
      echo ""
      echo "total inputs: $total (inputs + up to 5 repros per harness, debug and"
      echo "NDEBUG builds, under crashes/<harness>/)"
    } > $out/report.txt
    echo "$total" > $out/count.txt
    cat $out/report.txt
  '';
in
{
  inherit
    fuzz
    fuzz-release
    fuzz-seeds
    fuzz-run
    ;
}
