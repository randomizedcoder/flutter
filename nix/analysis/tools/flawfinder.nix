# flawfinder — CWE-tagged risky-call scan over the engine subset's C/C++
# (no build needed). Level >= 2. Most hits are memcpy/strlen/char[] in code
# that bounds them; the report is a list of places to look, not bugs.
#
{ pkgs, analysisLib, src }:

let
  runner = pkgs.writeShellApplication {
    name = "run-flawfinder";
    runtimeInputs = with pkgs; [ flawfinder coreutils gnugrep gnused ];
    text = ''
      source_dir="$1"
      output_dir="$2"
      cd "$source_dir"

      flawfinder --minlevel=2 --columns --context --singleline \
        engine/src/flutter > "$output_dir/report.txt" 2>&1 || true
      flawfinder --minlevel=2 --dataonly --csv \
        engine/src/flutter > "$output_dir/report.csv" 2>/dev/null || true

      grep -oP 'Hits = \K[0-9]+' "$output_dir/report.txt" \
        > "$output_dir/count.txt" || echo 0 > "$output_dir/count.txt"
      grep -oE '\[[0-9]\] \([a-z]+\) [a-zA-Z_0-9]+' "$output_dir/report.txt" \
        | sort | uniq -c | sort -rn > "$output_dir/by-function.txt" || true
      echo "flawfinder: $(cat "$output_dir/count.txt") hits (level >= 2)"
    '';
  };
in
analysisLib.mkSourceReport "flawfinder" src runner
