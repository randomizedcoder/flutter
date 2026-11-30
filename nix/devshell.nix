# nix develop: the engine subset's build deps plus every analysis tool, for
# iterating on a harness or re-running one tool by hand. See README.md.
#
{
  pkgs,
  engine,
  borrir,
}:

pkgs.mkShell.override { stdenv = pkgs.clangStdenv; } {
  inputsFrom = [ engine.full ];
  packages = with pkgs; [
    clang-tools
    llvmPackages.llvm
    cppcheck
    flawfinder
    semgrep
    shellcheck
    python3
    jq
    borrir
  ];
  shellHook = ''
    export ASAN_SYMBOLIZER_PATH=${pkgs.llvm}/bin/llvm-symbolizer
    echo "flutter engine analysis shell: see nix/README.md"
  '';
}
