# borrir — borrIR, an affine-ownership / NLL borrow checker for LLVM IR
# (github:fzakaria/borrir), over the subset's per-TU IR from ../../ir.nix.
#
# Experimental and not in any tier. borrIR is intraprocedural and only
# tracks malloc/calloc/aligned_alloc/free and noalias returns. This code
# allocates with new/delete, std containers, smart pointers and g_malloc /
# g_free / g_object_unref, all invisible to it, so expect low yield. It does
# not model NULL checks, so `p = malloc(); if (!p) return;` reports E0007.
#
# A self-test (../selftest/borrir_{bad,good}.cc, same flags as the IR
# build) runs first and fails the build if borrIR misses the seeded bugs.
#
{
  pkgs,
  analysisLib,
  ir,
  borrir,
}:

let
  llvm = pkgs.llvmPackages.llvm;

  runner = pkgs.writeShellApplication {
    name = "run-borrir";
    runtimeInputs = [
      borrir
      pkgs.clang
      llvm
      pkgs.python3
    ];
    text = ''
      ir_dir=$1/ll
      output_dir=$2
      selftest=$(mktemp -d)

      for t in bad good; do
        clang++ -c ${ir.irCflags} \
          -o "$selftest/borrir_$t.o" ${../selftest}/borrir_$t.cc
        opt -passes=mem2reg "$selftest/borrir_$t.o" -o "$selftest/borrir_$t.bc"
        llvm-dis "$selftest/borrir_$t.bc" -o "$selftest/borrir_$t.ll"
      done

      python3 ${../drivers/borrir-driver.py} "$ir_dir" "$output_dir" \
        "$selftest/borrir_bad.ll" "$selftest/borrir_good.ll"

      ${analysisLib.countUnique}
      echo "borrir: $(cat "$output_dir/count.txt") unique findings"
    '';
  };
in
# Runner receives <ir-drv> <output-dir>, the same shape as the compile-DB tools.
analysisLib.mkCompileDbReport "borrir" runner ir
