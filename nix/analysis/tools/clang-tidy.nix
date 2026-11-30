# clang-tidy — bug-finding check families (../configs/clang-tidy.yaml) over
# the production TUs (compile DB prod-files.txt; tests are not reported).
#
{ pkgs, analysisLib, compileDb }:

let
  config = ../configs/clang-tidy.yaml;

  runner = pkgs.writeShellApplication {
    name = "run-clang-tidy";
    runtimeInputs = with pkgs; [ clang-tools coreutils findutils gnugrep gnused ];
    text = ''
      compile_db="$1"
      output_dir="$2"

      xargs -a "$compile_db/prod-files.txt" -P "''${NIX_BUILD_CORES:-4}" -n 4 \
        clang-tidy -p "$compile_db" --config-file=${config} --quiet \
        > "$output_dir/report.txt" 2> "$output_dir/stderr.txt" || true

      ${analysisLib.countUnique}
      grep -oE '\[[a-z0-9.,-]+\]$' "$output_dir/unique.txt" | sort | uniq -c \
        | sort -rn > "$output_dir/by-check.txt" || true
      # Compile errors mean the DB is wrong and findings are not trustworthy.
      grep -c 'clang-diagnostic-error' "$output_dir/unique.txt" \
        > "$output_dir/compile-errors.txt" || echo 0 > "$output_dir/compile-errors.txt"
      echo "clang-tidy: $(cat "$output_dir/count.txt") unique findings," \
        "$(cat "$output_dir/compile-errors.txt") compile errors"
    '';
  };
in
analysisLib.mkCompileDbReport "clang-tidy" runner compileDb
