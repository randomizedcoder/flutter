# Analysis entry point. Exports a flat attrset of analysis-* targets:
#
#   analysis-<tool>        one report (see tools/)
#   analysis-compile-db    the compile_commands.json the DB tools share
#   analysis-borrir        borrIR over ../ir.nix (experimental, no tier)
#   analysis-{quick,standard,deep}  composites (composites.nix)
#
{
  pkgs,
  lib,
  source,
  engine,
  compileDb,
  fuzz,
  ir,
  borrir,
}:

let
  analysisLib = import ./lib.nix { inherit pkgs lib; };

  withDb = { inherit pkgs analysisLib compileDb; };

  tools = {
    flawfinder = import ./tools/flawfinder.nix {
      inherit pkgs analysisLib;
      src = source.code;
    };
    semgrep = import ./tools/semgrep.nix {
      inherit pkgs analysisLib;
      src = source.code;
    };
    shellcheck = import ./tools/shellcheck.nix {
      inherit pkgs analysisLib;
      src = source.shell;
    };

    cppcheck = import ./tools/cppcheck.nix withDb;
    clang-tidy = import ./tools/clang-tidy.nix withDb;
    clang-analyzer = import ./tools/clang-analyzer.nix withDb;

    gcc-warnings = import ./tools/gcc-warnings.nix { inherit pkgs lib analysisLib engine; };
    sanitizers = import ./tools/sanitizers.nix { inherit pkgs engine analysisLib; };

    # Experimental: not in any composite tier.
    borrir = import ./tools/borrir.nix { inherit pkgs analysisLib ir borrir; };
  };

  composites = import ./composites.nix {
    inherit pkgs lib;
    reports = tools // {
      inherit (fuzz) fuzz-run;
    };
  };
in
{
  targets =
    lib.mapAttrs' (name: value: lib.nameValuePair "analysis-${name}" value) (tools // composites)
    // {
      analysis-compile-db = compileDb;
    };
}
