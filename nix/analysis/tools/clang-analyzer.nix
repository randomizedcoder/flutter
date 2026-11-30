# clang-analyzer — Clang Static Analyzer (clang++ --analyze), incl.
# alpha.security/unix/cplusplus, over the production TUs.
#
# Path-sensitive and slow: one process per TU, in parallel, via
# ../drivers/analyzer-driver.py. See coverage.txt for TUs that failed.
#
{ pkgs, analysisLib, compileDb }:

let
  runner = pkgs.writeShellApplication {
    name = "run-clang-analyzer";
    runtimeInputs = with pkgs; [ python3 gnused ];
    text = ''
      output_dir="$2"
      python3 ${../drivers/analyzer-driver.py} "$1" "$2"
      for f in report.txt unique.txt coverage.txt; do
        sed -i '${analysisLib.stripStore}' "$output_dir/$f"
      done
    '';
  };
in
analysisLib.mkCompileDbReport "clang-analyzer" runner compileDb
