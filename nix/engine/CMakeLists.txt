# Scoped CMake build of Flutter engine C++ that builds without a gclient
# checkout: fml, shell/platform/common (+ client_wrapper) and the Linux GTK
# embedder. Third-party deps come from nixpkgs through a shim include tree
# (SHIM_DIR) that maps the engine's "third_party/..." include paths onto
# them. Source lists are in sources.cmake, copied from each BUILD.gn.
#
#   -DFLUTTER_SRC=<engine/src>    directory that contains flutter/
#   -DSHIM_DIR=<dir>              shim include tree (see ../engine.nix)
#   -DFLUTTER_TESTS=ON            also build the curated gtest unit tests
#
cmake_minimum_required(VERSION 3.20)
project(flutter_engine_subset C CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

option(FLUTTER_TESTS "Build the curated unit tests" OFF)

if(NOT FLUTTER_SRC OR NOT SHIM_DIR)
  message(FATAL_ERROR "FLUTTER_SRC and SHIM_DIR are required")
endif()

set(F ${FLUTTER_SRC}/flutter)
include(${CMAKE_CURRENT_LIST_DIR}/sources.cmake)

find_package(PkgConfig REQUIRED)
pkg_check_modules(GTK REQUIRED IMPORTED_TARGET gtk+-3.0)
pkg_check_modules(EPOXY REQUIRED IMPORTED_TARGET epoxy)
pkg_check_modules(WAYLAND REQUIRED IMPORTED_TARGET wayland-client wayland-egl egl)
find_package(absl REQUIRED)
find_package(ICU REQUIRED COMPONENTS uc i18n data)

# //flutter:config and //flutter/common:flutter_config (debug runtime mode).
add_library(flutter_config INTERFACE)
target_include_directories(flutter_config INTERFACE
  ${FLUTTER_SRC} ${F} ${SHIM_DIR})
target_compile_definitions(flutter_config INTERFACE
  FLUTTER_RUNTIME_MODE_DEBUG=1
  FLUTTER_RUNTIME_MODE_PROFILE=2
  FLUTTER_RUNTIME_MODE_RELEASE=3
  FLUTTER_RUNTIME_MODE_JIT_RELEASE=4
  "DART_LEGACY_API=[[deprecated]]"
  FLUTTER_RUNTIME_MODE=1
  FLUTTER_JIT_RUNTIME=1
  _LIBCPP_DISABLE_DEPRECATION_WARNINGS
  RAPIDJSON_HAS_STDSTRING=1)
# The engine is normally built against libc++, whose headers pull in
# <climits> transitively; with libstdc++ fml/message_loop_task_queues.cc
# (ULONG_MAX) does not compile without it.
target_compile_options(flutter_config INTERFACE
  "$<$<COMPILE_LANGUAGE:CXX>:SHELL:-include climits>")

add_library(fml STATIC ${FML_SOURCES})
target_link_libraries(fml PUBLIC flutter_config
  absl::int128 absl::symbolize ICU::uc ICU::i18n ICU::data pthread dl)

# Dart C API symbols fml/trace_event.cc and isolate_scope.cc reference; the
# real ones live in libdart, which is not part of this build.
add_library(dart_stubs STATIC ${CMAKE_CURRENT_LIST_DIR}/shims/dart_stubs.cc)
target_link_libraries(dart_stubs PUBLIC flutter_config)

add_library(common_cpp STATIC ${COMMON_SOURCES})
target_include_directories(common_cpp PUBLIC
  ${F}/shell/platform/common/public
  ${F}/shell/platform/common/client_wrapper/include)
target_compile_definitions(common_cpp PUBLIC FLUTTER_DESKTOP_LIBRARY)
target_link_libraries(common_cpp PUBLIC fml)

add_library(client_wrapper STATIC ${CLIENT_WRAPPER_SOURCES})
target_include_directories(client_wrapper PUBLIC
  ${F}/shell/platform/common/public
  ${F}/shell/platform/common/client_wrapper/include
  ${F}/shell/platform/common/client_wrapper/include/flutter)
target_link_libraries(client_wrapper PUBLIC flutter_config)
# App templates (windows/linux runner CMakeLists) build the wrapper as C++17;
# under C++20 with libstdc++ EncodableValue's recursive operator<=> does not
# compile.
set_target_properties(client_wrapper PROPERTIES CXX_STANDARD 17)

add_library(flutter_linux STATIC ${LINUX_SOURCES})
target_include_directories(flutter_linux PUBLIC ${F}/shell/platform/linux/public)
target_compile_definitions(flutter_linux PUBLIC
  FLUTTER_LINUX_COMPILATION FLUTTER_ENGINE_NO_PROTOTYPES)
target_compile_options(flutter_linux PUBLIC -Wno-deprecated-volatile)
target_link_libraries(flutter_linux PUBLIC common_cpp fml
  PkgConfig::GTK PkgConfig::EPOXY PkgConfig::WAYLAND)

if(FLUTTER_TESTS)
  find_package(GTest REQUIRED)
  enable_testing()

  # Stand-in for flutter/testing/testing.h (the real one needs Skia).
  add_library(test_shims INTERFACE)
  target_include_directories(test_shims BEFORE INTERFACE
    ${CMAKE_CURRENT_LIST_DIR}/shims/test_include)
  link_libraries(test_shims)

  add_executable(fml_unittests ${FML_TEST_SOURCES})
  target_link_libraries(fml_unittests fml dart_stubs GTest::gtest GTest::gmock GTest::gtest_main)
  add_test(NAME fml_unittests COMMAND fml_unittests)

  add_executable(common_cpp_unittests ${COMMON_TEST_SOURCES})
  target_include_directories(common_cpp_unittests PRIVATE ${F}/shell/platform/common/client_wrapper)
  target_link_libraries(common_cpp_unittests common_cpp dart_stubs GTest::gtest GTest::gmock GTest::gtest_main)
  add_test(NAME common_cpp_unittests COMMAND common_cpp_unittests)

  add_executable(client_wrapper_unittests ${CLIENT_WRAPPER_TEST_SOURCES})
  target_include_directories(client_wrapper_unittests PRIVATE
    ${F}/shell/platform/common/client_wrapper)
  set_target_properties(client_wrapper_unittests PROPERTIES CXX_STANDARD 17)
  target_link_libraries(client_wrapper_unittests client_wrapper GTest::gtest GTest::gmock GTest::gtest_main)
  add_test(NAME client_wrapper_unittests COMMAND client_wrapper_unittests)

  add_executable(flutter_linux_codec_unittests ${LINUX_TEST_SOURCES})
  # fl_standard_message_codec_test.cc calls unqualified isnan/isinf.
  target_compile_options(flutter_linux_codec_unittests PRIVATE "SHELL:-include math.h")
  target_link_libraries(flutter_linux_codec_unittests flutter_linux dart_stubs GTest::gtest GTest::gmock GTest::gtest_main)
  add_test(NAME flutter_linux_codec_unittests COMMAND flutter_linux_codec_unittests)
endif()

# libFuzzer harnesses (../fuzz/harness/fuzz_<name>.cc). CFLAGS must already
# carry -fsanitize=fuzzer-no-link (see ../fuzz/default.nix); only the final
# link adds libFuzzer's main().
option(FLUTTER_FUZZERS "Build the libFuzzer harnesses" OFF)
if(FLUTTER_FUZZERS)
  set(FUZZ_HARNESS_DIR ${CMAKE_CURRENT_LIST_DIR}/../fuzz/harness)
  foreach(h ${FUZZ_HARNESSES})
    add_executable(fuzz_${h} ${FUZZ_HARNESS_DIR}/fuzz_${h}.cc)
    target_include_directories(fuzz_${h} PRIVATE ${FUZZ_HARNESS_DIR})
    target_link_libraries(fuzz_${h} flutter_linux common_cpp client_wrapper fml dart_stubs)
    target_link_options(fuzz_${h} PRIVATE -fsanitize=fuzzer)
  endforeach()
  # EncodableValue needs C++17 with libstdc++ (see client_wrapper above).
  if(TARGET fuzz_standard_codec)
    set_target_properties(fuzz_standard_codec PROPERTIES CXX_STANDARD 17)
  endif()
endif()
