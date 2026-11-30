# compile_commands.json for the engine subset (prod + unit tests).
#
# Runs only CMake's configure step (with clang, the compiler every DB tool
# speaks), then ../drivers/gen-compile-db.py appends the cc-wrapper's
# implicit include flags so clang-tidy, cppcheck and clang --analyze see
# exactly what the compiler saw. Every path is an absolute store path.
#
# Output:
#   $out/compile_commands.json   entries tagged kind = prod | test | shim
#   $out/prod-files.txt          production TUs (what the tools report on)
#   $out/test-files.txt          unit-test TUs
#
{ pkgs, engine }:

pkgs.clangStdenv.mkDerivation {
  name = "flutter-compile-db";
  inherit (engine.full) src sourceRoot;

  nativeBuildInputs = [
    pkgs.cmake
    pkgs.ninja
    pkgs.pkg-config
    pkgs.python3
  ];
  buildInputs = engine.buildDeps;

  cmakeBuildType = "None";
  cmakeFlags = engine.cmakeFlagsFor true;
  dontBuild = true;

  installPhase = ''
    mkdir -p $out
    extra="$NIX_CFLAGS_COMPILE"
    for f in cc-cflags libc-cflags libcxx-cxxflags; do
      [ -f "$NIX_CC/nix-support/$f" ] && extra="$extra $(cat "$NIX_CC/nix-support/$f")"
    done
    # shellcheck disable=SC2086
    python3 ${./drivers/gen-compile-db.py} compile_commands.json "$out" $extra
  '';

  dontFixup = true;
}
