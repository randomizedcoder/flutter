# gcc-warnings — the engine subset (libraries, no tests) built with gcc and
# a wide C++ -W set (lib.nix gccWarningFlags).
#
# The build keeps going (-k), so the report covers every TU. by-flag.txt ranks
# the warning kinds, which is the useful view: -Wconversion and
# -Wsign-conversion alone are most of the count.
#
{ pkgs, lib, analysisLib, engine }:

engine.mkEngine {
  pname = "analysis-gcc-warnings";
  cflags = "-O2 -g ${lib.concatStringsSep " " analysisLib.gccWarningFlags}";
  tests = false;

  buildPhase = ''
    runHook preBuild
    # Keep going past failing TUs, whichever generator CMake picked.
    if [ -f build.ninja ]; then
      ninja -k 0 -j "$NIX_BUILD_CORES" > build.log 2>&1 || true
    else
      make -k -j "$NIX_BUILD_CORES" > build.log 2>&1 || true
    fi
    runHook postBuild
  '';

  installPhase = ''
    mkdir -p $out
    output_dir=$out
    grep -E ': (warning|error): ' build.log > $out/report.txt || true
    ${analysisLib.countUnique}
    grep -oE '\[-W[a-z0-9=+-]+\]$' $out/unique.txt | sort | uniq -c | sort -rn \
      > $out/by-flag.txt || true
    sed '${analysisLib.stripStore}' build.log > $out/build.log
    echo "gcc-warnings: $(cat $out/count.txt) unique warnings"
  '';

  dontFixup = true;
}
