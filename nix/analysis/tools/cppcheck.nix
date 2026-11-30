# cppcheck — value-flow and bug checks over the production TUs of the
# compile DB (tests excluded). Dependency headers are not reported.
#
# Most of the count is style on GObject code: dangerousTypeCast/cstyleCast
# are the G_OBJECT()-style cast macros, uninitMemberVarNoCtor the GObject
# instance structs (zero-filled by g_object_new). Read by-check.txt and the
# error/warning severities. parse-errors.txt lists TUs cppcheck could not
# preprocess; it should be empty, or the count means little.
#
{ pkgs, analysisLib, compileDb }:

let
  # cppcheck does not know the compiler's predefined macros, so
  # fml/build_config.h, absl/numeric/int128.h and dart_api.h stop at their
  # #error for unknown platforms. The runner force-includes what the
  # compiler predefines plus these function-like macros, which cppcheck
  # cannot evaluate in #if.
  extraPredefs = pkgs.writeText "cppcheck-extra-predefs.h" ''
    #define __has_feature(x) 0
    #define __has_builtin(x) 0
    #define ATK_CHECK_VERSION(a, b, c) 1
    #define PANGO_VERSION_CHECK(a, b, c) 1
    #define GLIB_CHECK_VERSION(a, b, c) 1
    #define GTK_CHECK_VERSION(a, b, c) 1
  '';

  # Production TUs only, without the forced "-include climits": an include
  # cppcheck cannot resolve aborts the whole TU.
  filterDb = pkgs.writeText "cppcheck-filter.jq" ''
    ($prod | split("\n")) as $p
    | [.[] | select(.file as $f | $p | index($f))
       | .arguments |= (. as $a | [range(0; length) as $i
           | select(($a[$i] == "-include")
                    or ($i > 0 and $a[$i - 1] == "-include") | not)
           | $a[$i]])]
  '';

  runner = pkgs.writeShellApplication {
    name = "run-cppcheck";
    runtimeInputs = with pkgs; [ cppcheck coreutils gnugrep gnused jq ];
    text = ''
      compile_db="$1"
      output_dir="$2"
      mkdir -p "$TMPDIR/cppcheck-build"

      jq --rawfile prod "$compile_db/prod-files.txt" -f ${filterDb} \
        "$compile_db/compile_commands.json" > "$TMPDIR/prod.json"

      cxx=$(jq -r '.[0].arguments[0]' "$TMPDIR/prod.json")
      { "$cxx" -dM -E -x c++ -std=c++20 /dev/null; cat ${extraPredefs}; } \
        > "$TMPDIR/predef.h"

      common=(
        --project="$TMPDIR/prod.json"
        --include="$TMPDIR/predef.h"
        '--enable=warning,style,performance,portability'
        --inconclusive
        --library=posix
        --library=gtk
        --std=c++20
        --cppcheck-build-dir="$TMPDIR/cppcheck-build"
        --suppress=missingIncludeSystem
        --suppress=missingInclude
        --suppress=unmatchedSuppression
        --suppress='*:/nix/store/*-dev/*'
        --suppress='*:/nix/store/*-shim/*'
        --suppress='*:/nix/store/*-rapidjson-*'
        --suppress='*:/nix/store/*-gcc-*'
        --suppress='*:/nix/store/*-dart-sdk-headers/*'
        -j "''${NIX_BUILD_CORES:-4}"
        --quiet
      )

      cppcheck "''${common[@]}" \
        --template='{file}:{line}:{column}: {severity}: {message} [{id}]' \
        2> "$output_dir/report.txt" || true
      sed -i '${analysisLib.stripStore}' "$output_dir/report.txt"

      grep -E ': (error|warning|style|performance|portability): ' \
        "$output_dir/report.txt" | sort -u > "$output_dir/unique.txt" || true
      wc -l < "$output_dir/unique.txt" | tr -d ' ' > "$output_dir/count.txt"
      grep -oE '\[[A-Za-z0-9_]+\]$' "$output_dir/unique.txt" | sort | uniq -c \
        | sort -rn > "$output_dir/by-check.txt" || true
      grep -E '\[(syntaxError|preprocessorErrorDirective|missingIncludeExplicit)\]$' \
        "$output_dir/unique.txt" > "$output_dir/parse-errors.txt" || true
      grep -E ': (error|warning): ' "$output_dir/unique.txt" \
        | grep -vE '\[(dangerousTypeCast|uninitMemberVarNoCtor)\]$' \
        > "$output_dir/errors-warnings.txt" || true
      echo "cppcheck: $(cat "$output_dir/count.txt") findings," \
        "$(wc -l < "$output_dir/parse-errors.txt") parse errors"
    '';
  };
in
analysisLib.mkCompileDbReport "cppcheck" runner compileDb
