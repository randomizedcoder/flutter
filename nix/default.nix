# Per-system aggregator: wires the engine subset build, analysis, IR and
# fuzzing modules into the flake's packages, apps, checks and devShells.
#
{
  pkgs,
  lib,
  root,
  borrir,
}:

let
  source = import ./source.nix { inherit lib root; };

  engine = import ./engine.nix {
    inherit pkgs lib;
    src = source.build;
  };

  compileDb = import ./analysis/compile-db.nix { inherit pkgs engine; };

  ir = import ./ir.nix { inherit pkgs compileDb; };

  fuzz = import ./fuzz { inherit pkgs lib engine; };

  analysis = import ./analysis {
    inherit
      pkgs
      lib
      source
      engine
      compileDb
      fuzz
      ir
      borrir
      ;
  };

  repro = import ./repro {
    inherit pkgs;
    src = source.build;
  };

  devShell = import ./devshell.nix { inherit pkgs engine borrir; };
in
{
  packages = analysis.targets // repro // {
    default = engine.full;
    engine = engine.full;
    engine-asan = engine.asan;
    engine-ir = ir;
    inherit (fuzz)
      fuzz
      fuzz-release
      fuzz-seeds
      fuzz-run
      ;
  };

  apps = {
    # nix run .#fuzz -- [SECONDS]   (FUZZ_WORKDIR, FUZZ_ONLY, FUZZ_JOBS, FUZZ_FORKS)
    fuzz = {
      type = "app";
      program = "${fuzz.fuzz}/bin/run-fuzzers";
    };
    fuzz-release = {
      type = "app";
      program = "${fuzz.fuzz-release}/bin/run-fuzzers";
    };
  };

  checks = {
    engine = engine.full;
    analysis-quick = analysis.targets.analysis-quick;
    inherit (fuzz) fuzz-seeds;
  };

  devShells.default = devShell;
}
