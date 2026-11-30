# sanitizers — the subset's unit tests (fml, common, client_wrapper, Linux
# codecs/FlValue) built with clang ASan + UBSan + LSan (engine.asan,
# recoverable) and run with halt_on_error=0.
#
# count.txt is the number of distinct sanitizer reports (by first
# in-tree location); each raw report is kept under reports/. gtest
# failures are listed separately in tests.txt: under the sanitizers a test
# can fail without a report, and that is not counted as a finding.
#
{ pkgs, engine, analysisLib }:

pkgs.runCommand "analysis-sanitizers"
  {
    nativeBuildInputs = [
      pkgs.coreutils
      pkgs.gnugrep
      pkgs.gnused
      pkgs.gawk
    ];
  }
  ''
    mkdir -p $out/reports $out/logs
    export HOME=$TMPDIR
    export ASAN_SYMBOLIZER_PATH=${pkgs.llvm}/bin/llvm-symbolizer
    : > $out/tests.txt

    for t in ${engine.asan}/bin/*_unittests; do
      name=$(basename "$t")
      export ASAN_OPTIONS="log_path=$out/reports/$name:halt_on_error=0:detect_leaks=1"
      export UBSAN_OPTIONS="log_path=$out/reports/$name:print_stacktrace=1:halt_on_error=0"
      status=0
      "$t" > "$out/logs/$name.log" 2>&1 || status=$?
      printf '%-36s exit %s  %s\n' "$name" "$status" \
        "$(grep -E '^\[  (PASSED|FAILED)  \]' "$out/logs/$name.log" | tr '\n' ' ')" \
        >> $out/tests.txt
      grep -E '^\[  FAILED  \] [A-Za-z]' "$out/logs/$name.log" \
        | sed "s/^/    /" >> $out/tests.txt || true
    done

    sed -i '${analysisLib.stripStore}' $out/reports/* 2>/dev/null || true

    # One line per report: kind + first frame in engine/src/flutter.
    for f in $out/reports/*; do
      [ -f "$f" ] || continue
      awk -v src="$(basename "$f" | sed 's/\.[0-9]*$//')" '
        /runtime error:/ {
          sub(/^.*engine\/src\/flutter\//, "");
          print src ": UBSan: " $0; next }
        /ERROR: (Address|Leak)Sanitizer/ { kind=$0; sub(/^.*ERROR: /, "", kind);
          sub(/ on .*/, "", kind); want=1; next }
        want && /engine\/src\/flutter\// {
          loc=$0; sub(/^.*engine\/src\/flutter\//, "", loc);
          print src ": " kind " at " loc; want=0 }
      ' "$f"
    done | sort | uniq -c | sort -rn > $out/by-location.txt

    {
      echo "=== unit tests under ASan + UBSan (recoverable) ==="
      cat $out/tests.txt
      echo ""
      echo "=== distinct sanitizer reports (count  binary: kind at location) ==="
      cat $out/by-location.txt
    } > $out/report.txt

    wc -l < $out/by-location.txt | tr -d ' ' > $out/count.txt
    cat $out/report.txt
  ''
