# Filesets: what the build and the scanners see. Keeping these narrow keeps
# derivation inputs small (the repo is ~1 GB) and rebuilds rare.
#
#   build   engine subset the CMake build compiles + nix/engine (CMake files)
#           + nix/fuzz/harness (built by the same CMake project)
#           + nix/repro sources
#   code    C/C++ the source scanners read (same engine subset; no tests
#           excluded: scanners report on test code too, tagged by path)
#   shell   shell scripts for shellcheck
#
{ lib, root }:

let
  fs = lib.fileset;
  engine = root + "/engine/src/flutter";

  cppTree = fs.unions [
    (engine + "/fml")
    (engine + "/common/constants.h")
    (engine + "/shell/platform/common")
    (engine + "/shell/platform/linux")
    (engine + "/shell/platform/embedder/embedder.h")
    (engine + "/shell/platform/embedder/test_utils")
  ];

  toSource = fileset: fs.toSource { inherit root fileset; };
in
{
  build = toSource (fs.unions [
    cppTree
    (root + "/nix/engine")
    (root + "/nix/fuzz/harness")
    (root + "/nix/repro/text_input_surrogate.cc")
    (root + "/nix/repro/ascii_trie_signed_char.cc")
    (root + "/nix/repro/json_envelope.cc")
  ]);

  code = toSource (
    fs.intersection cppTree (
      fs.fileFilter (f: f.hasExt "cc" || f.hasExt "h" || f.hasExt "c") engine
    )
  );

  shell = toSource (fs.unions [
    (fs.fileFilter (f: f.hasExt "sh") (root + "/bin"))
    (root + "/bin/flutter")
    (root + "/bin/dart")
    (fs.fileFilter (f: f.hasExt "sh") (engine + "/tools"))
    (fs.fileFilter (f: f.hasExt "sh") (engine + "/ci"))
  ]);
}
