# Flutter engine C++: static analysis, LLVM IR checks and fuzzing.
#
# Covers a scoped, real subset of the engine that builds without a gclient
# checkout: fml, shell/platform/common (+ client_wrapper) and the Linux GTK
# embedder, with third-party deps from nixpkgs (nix/engine.nix). Details,
# caveats and how to read results: nix/README.md. Findings: FINDINGS.md.
#
#   nix build .#engine               subset libs + unit tests (gcc; tests run)
#   nix build .#engine-asan          the same with clang ASan + UBSan
#   nix build .#engine-ir            prod TUs as LLVM IR (.bc/.ll + engine.bc)
#
#   nix build .#analysis-quick       flawfinder, semgrep, shellcheck
#   nix build .#analysis-standard    + cppcheck, clang-tidy, gcc-warnings
#   nix build .#analysis-deep        + clang-analyzer, sanitizers, fuzz-run
#   nix build .#analysis-<tool>      one tool; result/report.txt, count.txt
#   nix build .#analysis-borrir      borrIR over engine-ir (experimental)
#   nix build .#analysis-compile-db  compile_commands.json the tools share
#
#   nix build .#fuzz                 libFuzzer harnesses (ASan + UBSan)
#   nix build .#fuzz-release         the same with -DNDEBUG
#   nix build .#fuzz-seeds           replay the seed corpora (a check)
#   nix build .#fuzz-run             30 s per harness, crashes + repros
#   nix run .#fuzz -- 3600           fuzz 1 h per harness into ./fuzz-work
#
#   nix flake check                  engine (with tests), analysis-quick,
#                                    fuzz-seeds
#   nix develop                      build deps + every analysis tool
#
{
  description = "Flutter engine C++: static analysis, LLVM IR checks and fuzzing";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-utils.url = "github:numtide/flake-utils";
    borrir = {
      url = "github:fzakaria/borrir";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      flake-utils,
      borrir,
    }:
    flake-utils.lib.eachSystem [ "x86_64-linux" "aarch64-linux" ] (
      system:
      let
        pkgs = import nixpkgs { inherit system; };
        inherit (nixpkgs) lib;

        aggregator = import ./nix {
          inherit pkgs lib;
          root = ./.;
          borrir = borrir.packages.${system}.borrir;
        };
      in
      {
        inherit (aggregator)
          packages
          apps
          checks
          devShells
          ;
      }
    );
}
