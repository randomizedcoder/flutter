# Shared helpers for analysis derivations.
#
# Every report derivation writes at least:
#   $out/report.txt   human-readable findings
#   $out/count.txt    one integer, read by the composite summaries
#
# Paths in reports are rewritten from /nix/store/<hash>-source/... to
# repo-relative (engine/src/flutter/...), so reports diff cleanly between
# runs and match the repo.
#
{ pkgs, lib }:

let
  # sed program: store source paths -> repo-relative paths.
  stripStore = ''s#/nix/store/[a-z0-9]\{32\}-source/##g'';
in
{
  inherit stripStore;

  # Tool that scans raw source. Runner receives: <source-dir> <output-dir>
  mkSourceReport =
    name: src: runner:
    pkgs.runCommand "analysis-${name}" { nativeBuildInputs = [ runner ]; } ''
      mkdir -p $out
      ${lib.getExe runner} ${src} $out
    '';

  # Tool that needs compile_commands.json (../compile-db.nix).
  # Runner receives: <compile-db-dir> <output-dir>
  mkCompileDbReport =
    name: runner: compileDb:
    pkgs.runCommand "analysis-${name}" { nativeBuildInputs = [ runner ]; } ''
      mkdir -p $out
      ${lib.getExe runner} ${compileDb} $out
    '';

  # Runner snippet: make paths repo-relative, then count unique
  # "file:line:col: warning|error" lines in report.txt. Headers are compiled
  # once per TU, so raw counts overstate.
  countUnique = ''
    sed -i '${stripStore}' "$output_dir/report.txt"
    grep -E ': (warning|error): ' "$output_dir/report.txt" \
      | sort -u > "$output_dir/unique.txt" || true
    wc -l < "$output_dir/unique.txt" | tr -d ' ' > "$output_dir/count.txt"
  '';

  # Extra GCC warnings for analysis-gcc-warnings (C++). Chosen for bug
  # finding (conversions, shadowing, bounds, format, lifetime), not style.
  gccWarningFlags = [
    "-Wall"
    "-Wextra"
    "-Wformat=2"
    "-Wformat-overflow=2"
    "-Wformat-truncation=2"
    "-Wshadow"
    "-Wcast-qual"
    "-Wcast-align=strict"
    "-Wconversion"
    "-Wsign-conversion"
    "-Wduplicated-cond"
    "-Wduplicated-branches"
    "-Wlogical-op"
    "-Wnull-dereference"
    "-Wdouble-promotion"
    "-Wfloat-equal"
    "-Walloca"
    "-Wvla"
    "-Wimplicit-fallthrough=3"
    "-Wundef"
    "-Wstringop-overflow=4"
    "-Wstringop-truncation"
    "-Warray-bounds=2"
    "-Wtrampolines"
    "-Wnon-virtual-dtor"
    "-Woverloaded-virtual"
    "-Wdangling-reference"
    "-Wuse-after-free=3"
    "-Wmismatched-new-delete"
    "-Wunused-macros"
  ];
}
