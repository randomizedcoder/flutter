// Minimal stand-in for flutter/testing/testing.h, used only by the nix/
// unit-test build. The real header pulls in Skia (SkData), which is not
// part of this build. Tests compiled here only need gtest and the
// flutter::testing namespace.
#ifndef FLUTTER_NIX_SHIM_TESTING_TESTING_H_
#define FLUTTER_NIX_SHIM_TESTING_TESTING_H_

#include "gtest/gtest.h"

namespace flutter::testing {}  // namespace flutter::testing

#endif  // FLUTTER_NIX_SHIM_TESTING_TESTING_H_
