# Standalone repros for FINDINGS.md, built the way the engine ships:
# clang + libc++ + -fno-exceptions (the CMake subset uses libstdc++, whose
# std::wstring_convert does not throw in some of these cases).
#
#   repro-text-input   text_input_surrogate.cc: TextInputModel with a cursor
#                      inside a UTF-16 surrogate pair. A table of rows, each
#                      run in a child; the build fails if any row's outcome
#                      differs from its "expected" (so a fix shows up as a
#                      failing row to update).
#   repro-ascii-trie   ascii_trie_signed_char.cc: fml::AsciiTrie indexed with
#                      a signed char (ASan + UBSan array-bounds), same table
#                      shape.
#   repro-json-envelope
#                      json_envelope.cc: common JsonMethodCodec reading JSON
#                      values without type checks; built with assertions and
#                      with -DNDEBUG, report.txt has both tables.
#
{ pkgs, src }:

let
  stdenv = pkgs.llvmPackages.libcxxStdenv;
  e = "${src}/engine/src/flutter";

  jsonEnvelope = ndebug: ''
    $CXX -std=c++20 -fno-exceptions -O1 -g -w -DRAPIDJSON_HAS_STDSTRING=1 ${if ndebug then "-DNDEBUG" else ""} \
      -I ${src}/engine/src -I ${pkgs.rapidjson}/include \
      -I ${e}/shell/platform/common/client_wrapper/include \
      ${src}/nix/repro/json_envelope.cc \
      ${e}/shell/platform/common/json_method_codec.cc \
      ${e}/shell/platform/common/json_message_codec.cc \
      -o repro-${if ndebug then "ndebug" else "assert"}
  '';
in
{
  repro-text-input = stdenv.mkDerivation {
    name = "repro-text-input";
    dontUnpack = true;
    buildPhase = ''
      $CXX -std=c++20 -fno-exceptions -O1 -g -w \
        -I ${src}/engine/src -I ${e} -include climits \
        -DFLUTTER_RUNTIME_MODE=1 -DFLUTTER_RUNTIME_MODE_DEBUG=1 \
        -DFLUTTER_RUNTIME_MODE_PROFILE=2 -DFLUTTER_RUNTIME_MODE_RELEASE=3 \
        -DFLUTTER_RUNTIME_MODE_JIT_RELEASE=4 \
        ${src}/nix/repro/text_input_surrogate.cc \
        ${e}/shell/platform/common/text_input_model.cc \
        ${e}/fml/string_conversion.cc ${e}/fml/logging.cc \
        ${e}/fml/log_settings.cc ${e}/fml/log_settings_state.cc \
        -o repro
    '';
    installPhase = ''
      mkdir -p $out/bin
      cp repro $out/bin/repro-text-input
      ./repro 2>&1 | tee $out/report.txt
    '';
  };

  repro-ascii-trie = pkgs.clangStdenv.mkDerivation {
    name = "repro-ascii-trie";
    dontUnpack = true;
    hardeningDisable = [ "all" ];
    buildPhase = ''
      $CXX -std=c++20 -O1 -g -w \
        -fsanitize=address,array-bounds -fno-sanitize-recover=all \
        -I ${src}/engine/src -I ${e} -include climits \
        -DFLUTTER_RUNTIME_MODE=1 -DFLUTTER_RUNTIME_MODE_DEBUG=1 \
        -DFLUTTER_RUNTIME_MODE_PROFILE=2 -DFLUTTER_RUNTIME_MODE_RELEASE=3 \
        -DFLUTTER_RUNTIME_MODE_JIT_RELEASE=4 \
        ${src}/nix/repro/ascii_trie_signed_char.cc ${e}/fml/ascii_trie.cc \
        ${e}/fml/logging.cc ${e}/fml/log_settings.cc \
        ${e}/fml/log_settings_state.cc \
        -o repro
    '';
    installPhase = ''
      mkdir -p $out/bin
      cp repro $out/bin/repro-ascii-trie
      ./repro 2> $out/sanitizer.txt | tee $out/report.txt
    '';
  };

  repro-json-envelope = stdenv.mkDerivation {
    name = "repro-json-envelope";
    dontUnpack = true;
    buildPhase = jsonEnvelope false + jsonEnvelope true;
    installPhase = ''
      mkdir -p $out/bin
      cp repro-assert repro-ndebug $out/bin/
      { echo "== with assertions"; ./repro-assert
        echo "== -DNDEBUG"; ./repro-ndebug; } 2>&1 | tee $out/report.txt
    '';
  };
}
