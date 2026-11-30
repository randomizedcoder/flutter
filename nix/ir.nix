# The engine subset's production TUs as LLVM IR, for IR-level analysers
# (analysis-borrir).
#
# Every prod TU in the compile DB (analysis/compile-db.nix) is recompiled
# with its own command plus irFlags (analysis/drivers/ir-build.py):
#
#   -O0 -disable-O0-optnone   no optimisation, but leave functions
#                             optimisable; then only `opt -passes=mem2reg`,
#                             so pointers are SSA values (borrIR tracks SSA
#                             provenance, not alloca loads). Not -O1:
#                             InstCombine deletes malloc/free pairs and UB
#                             such as a double free before any checker sees
#                             them.
#   -fno-discard-value-names  IR names match the C++ source
#   -g                        !dbg locations, mapped back to file:line
#
# Output:
#   $out/bc/<path>.bc   one module per TU (path = engine/src/flutter/...)
#   $out/ll/<path>.ll   the same, disassembled
#   $out/engine.bc      every TU linked (llvm-link), for whole-program tools
#   $out/coverage.txt   TUs that did not compile, and the link result
#
{ pkgs, compileDb }:

let
  irFlags = [
    "-g"
    "-O0"
    "-Xclang"
    "-disable-O0-optnone"
    "-fno-discard-value-names"
    "-emit-llvm"
    # As the engine builds; also keeps invoke/landingpad out of the IR,
    # which borrIR cannot parse. No production TU here uses try/catch.
    "-fno-exceptions"
  ];
  llvm = pkgs.llvmPackages.llvm;
in
pkgs.runCommand "flutter-engine-ir"
  {
    nativeBuildInputs = [
      pkgs.python3
      llvm
    ];
    # Same flags for other C++ (analysis-borrir's self-test): compile with
    # `clang++ -c $irCflags`, then `opt -passes=mem2reg`.
    passthru.irCflags = toString irFlags;
  }
  ''
    mkdir -p $out
    python3 ${./analysis/drivers/ir-build.py} ${compileDb} $out ${toString irFlags}
    rm -rf $out/obj

    if find $out/bc -name '*.bc' -print0 | xargs -0 llvm-link -o $out/engine.bc 2> link.log; then
      echo "llvm-link: ok" >> $out/coverage.txt
    else
      echo "llvm-link: failed (see link.log)" >> $out/coverage.txt
      cp link.log $out/link.log
    fi
    cat $out/coverage.txt
  ''
