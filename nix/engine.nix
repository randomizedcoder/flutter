# The Flutter engine C++ subset (engine/CMakeLists.txt) built from nixpkgs
# deps, plus the variants the analysis and fuzzing modules share.
#
#   mkEngine { ... }   generic builder; arguments below
#   full               gcc, -O2, libs + unit tests (tests are run in check)
#   asan               clang ASan + UBSan (recoverable), unit tests built,
#                      run by analysis-sanitizers
#   shim               include tree mapping the engine's third_party/... paths
#                      onto nixpkgs (abseil, ICU, Dart SDK headers)
#
{
  pkgs,
  lib,
  src,
}:

let
  # Dart SDK: headers only (dart_api.h, dart_tools_api.h). libdart is not
  # linked; nix/engine/shims/dart_stubs.cc stands in for the few symbols used.
  dartHeaders = pkgs.runCommand "dart-sdk-headers" { } ''
    mkdir -p $out
    cp -r ${pkgs.dart}/include $out/include
  '';

  shim = pkgs.runCommand "flutter-third-party-shim" { } ''
    mkdir -p $out/third_party/icu/source $out/third_party/dart/runtime
    ln -s ${lib.getDev pkgs.abseil-cpp}/include $out/third_party/abseil-cpp
    ln -s ${lib.getDev pkgs.icu}/include $out/third_party/icu/source/common
    ln -s ${dartHeaders}/include $out/third_party/dart/runtime/include
  '';

  buildDeps = with pkgs; [
    gtk3
    libepoxy
    wayland
    libGL
    abseil-cpp
    icu
    rapidjson
    gtest
  ];

  # ASan + UBSan; shared by the asan variant, the fuzzers and the IR-free
  # sanitizer report.
  sanitizeFlags = "-fsanitize=address,undefined -fno-omit-frame-pointer";

  cmakeFlagsFor = tests: [
    "-DFLUTTER_SRC=${src}/engine/src"
    "-DSHIM_DIR=${shim}"
    "-DFLUTTER_TESTS=${if tests then "ON" else "OFF"}"
  ];

  mkEngine =
    {
      pname ? "flutter-engine-subset",
      stdenv ? pkgs.stdenv,
      cflags ? "-O2 -g",
      ldflags ? "",
      tests ? true,
      runTests ? tests,
      testEnv ? "",
      extraNativeBuildInputs ? [ ],
      extraCmakeFlags ? [ ],
      ...
    }@args:
    stdenv.mkDerivation (
      {
        inherit pname src;
        version = "0-unstable";

        sourceRoot = "source/nix/engine";

        nativeBuildInputs = [
          pkgs.cmake
          pkgs.ninja
          pkgs.pkg-config
        ]
        ++ extraNativeBuildInputs;
        buildInputs = buildDeps;

        cmakeBuildType = "None";
        cmakeFlags = cmakeFlagsFor tests ++ extraCmakeFlags;
        # CMake picks these up at configure time (cmakeFlags can't carry spaces).
        preConfigure = ''
          export CFLAGS=${lib.escapeShellArg cflags}
          export CXXFLAGS=${lib.escapeShellArg cflags}
          export LDFLAGS=${lib.escapeShellArg ldflags}
        '';

        doCheck = runTests;
        checkPhase = ''
          runHook preCheck
          ${testEnv}
          # Unit tests touch $HOME (fml file tests) and need no display.
          export HOME=$TMPDIR
          ctest --output-on-failure -j "$NIX_BUILD_CORES"
          runHook postCheck
        '';

        installPhase = ''
          runHook preInstall
          mkdir -p $out/lib $out/bin
          cp *.a $out/lib/
          for t in *_unittests; do [ -x "$t" ] && cp "$t" $out/bin/; done
          cp compile_commands.json $out/
          runHook postInstall
        '';

        passthru = {
          inherit sanitizeFlags shim;
        };
      }
      // removeAttrs args [
        "cflags"
        "ldflags"
        "tests"
        "runTests"
        "testEnv"
        "extraNativeBuildInputs"
        "extraCmakeFlags"
        "stdenv"
      ]
    );
in
{
  inherit
    mkEngine
    shim
    sanitizeFlags
    buildDeps
    cmakeFlagsFor
    ;

  full = mkEngine { };

  # Recoverable: analysis-sanitizers runs the tests with halt_on_error=0 so
  # one report does not hide the rest of a test binary.
  asan = mkEngine {
    pname = "flutter-engine-subset-asan";
    stdenv = pkgs.clangStdenv;
    cflags = "-O1 -g ${sanitizeFlags} -fsanitize-recover=address,undefined";
    ldflags = sanitizeFlags;
    hardeningDisable = [ "all" ];
    dontStrip = true;
    # Run by analysis-sanitizers, which records failures instead of
    # failing the build.
    runTests = false;
  };
}
