#!/usr/bin/env bash
set -euo pipefail

# Builds planegcs (cad-app-design.md SS5.2's 2D constraint solver, vendored
# per ROADMAP.md Phase 4) for macOS (native — headless kernel-bridge XCTest,
# no device/simulator needed) and iOS device + simulator (arm64 only, same
# as Vendor/build-occt.sh), then packages all three slices into one
# Vendor/planegcs.xcframework for CadKernel's CSketchBridge target to
# consume as a binaryTarget.
#
# Unlike build-occt.sh this needs no CMake/Ninja: LibsModule (see
# Vendor/planegcs/planegcs/CMakeLists.txt) is just 5 .cpp files, compiled
# directly. The only real dependency is Eigen (header-only, vendored at
# Vendor/eigen); planegcs's own Boost.Graph usage (2 algorithms, in GCS.cpp)
# is covered by hand-written shims in Vendor/planegcs-shim instead of
# vendoring Boost — see Vendor/planegcs-shim/README.md for exactly what's
# shimmed and why (confirmed by grepping the actual compiled sources, not
# guessed).
#
# Vendored per cad-app-design.md SS4.2's "vendor the build script in-repo"
# rationale, same as build-occt.sh.
#
# Usage: Vendor/build-planegcs.sh [macos-arm64|ios-arm64|ios-arm64-simulator|xcframework|all]
# Re-run with a single stage name to iterate on just that platform/step.
#
# Requires: Xcode command-line tools (xcrun, xcodebuild, libtool). No cmake/ninja.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
PLANEGCS_SRC="$REPO_ROOT/Vendor/planegcs/planegcs"
SHIM_DIR="$REPO_ROOT/Vendor/planegcs-shim"
EIGEN_DIR="$REPO_ROOT/Vendor/eigen"
BUILD_ROOT="$REPO_ROOT/Vendor/planegcs-build"
IOS_DEPLOYMENT_TARGET="17.0"

# LibsModule's own sources (Vendor/planegcs/planegcs/CMakeLists.txt) — not
# bindings.cpp, which is the Emscripten/embind entry point we don't use.
SOURCES=(GCS.cpp Geo.cpp Constraints.cpp SubSystem.cpp qp_eq.cpp)

# Headers CSketchBridge.mm needs to construct/drive a GCS::System: the
# solver core, geometry primitives, constraint classes, and the subsystem/
# shared-types headers they depend on.
PUBLIC_HEADERS=(GCS.h Geo.h Constraints.h SubSystem.h Util.h qp_eq.h)

# clang++ include order matters: shims must win over anything of the same
# name upstream (only Console.h collides — see planegcs-shim/README.md).
INCLUDE_FLAGS=(-I "$SHIM_DIR" -I "$PLANEGCS_SRC/headers" -I "$PLANEGCS_SRC" -I "$EIGEN_DIR")

compile_platform() {
  local platform="$1" sdk="$2" arch="$3"
  local build_dir="$BUILD_ROOT/$platform"
  local obj_dir="$build_dir/obj"
  local install_dir="$build_dir/install"
  mkdir -p "$obj_dir" "$install_dir/include" "$install_dir/lib"

  local target_flags=()
  if [[ -n "$sdk" ]]; then
    target_flags+=(-isysroot "$(xcrun --sdk "$sdk" --show-sdk-path)" -arch "$arch")
    case "$sdk" in
      iphoneos) target_flags+=("-mios-version-min=$IOS_DEPLOYMENT_TARGET") ;;
      iphonesimulator) target_flags+=("-mios-simulator-version-min=$IOS_DEPLOYMENT_TARGET") ;;
    esac
  fi

  local objs=()
  for src in "${SOURCES[@]}"; do
    local obj="$obj_dir/${src%.cpp}.o"
    echo "compiling $platform: $src"
    xcrun clang++ -std=c++20 -O2 -fPIC \
      "${INCLUDE_FLAGS[@]}" ${target_flags[@]+"${target_flags[@]}"} \
      -c "$PLANEGCS_SRC/$src" -o "$obj"
    objs+=("$obj")
  done

  libtool -static -o "$install_dir/lib/libplanegcs.a" "${objs[@]}"

  # Bundle every header a *consumer* of libplanegcs.a needs (planegcs's own
  # public headers, its FreeCAD-macro headers, this repo's boost/Console
  # shims, and Eigen) into the xcframework's own Headers dir, not just
  # $INCLUDE_FLAGS. Xcode's SwiftPM package integration (unlike plain `swift
  # build`) does not reliably honor a target's `unsafeFlags -I` cxxSettings
  # when *other* targets import its module -- CSketchBridge built clean via
  # `swift build` but failed via `xcodebuild` with "Geo.h: boost/math/
  # constants/constants.hpp file not found" until these were bundled here,
  # the same way the xcframework's own OCCT headers are already
  # auto-propagated (see Package.swift's occtHeaders/planegcsHeaders comment).
  for h in "${PUBLIC_HEADERS[@]}"; do
    cp "$PLANEGCS_SRC/$h" "$install_dir/include/"
  done
  cp "$PLANEGCS_SRC/headers/FCConfig.h" "$PLANEGCS_SRC/headers/FCGlobal.h" "$install_dir/include/"
  # Shim tree (boost/, boost_graph_adjacency_list.hpp, Console.h) --
  # excludes README.md, which isn't a header.
  find "$SHIM_DIR" -type f ! -name '*.md' | while read -r f; do
    local rel="${f#"$SHIM_DIR"/}"
    mkdir -p "$install_dir/include/$(dirname "$rel")"
    cp "$f" "$install_dir/include/$rel"
  done
  # Eigen is header-only; GCS.h/SubSystem.h/qp_eq.h only ever include it as
  # <Eigen/...>, so only the top-level Eigen/ umbrella-header tree is needed.
  cp -R "$EIGEN_DIR/Eigen" "$install_dir/include/Eigen"

  echo "Built $install_dir/lib/libplanegcs.a"
}

make_xcframework() {
  local out="$REPO_ROOT/Vendor/planegcs.xcframework"
  rm -rf "$out"
  xcodebuild -create-xcframework \
    -library "$BUILD_ROOT/macos-arm64/install/lib/libplanegcs.a" \
    -headers "$BUILD_ROOT/macos-arm64/install/include" \
    -library "$BUILD_ROOT/ios-arm64/install/lib/libplanegcs.a" \
    -headers "$BUILD_ROOT/ios-arm64/install/include" \
    -library "$BUILD_ROOT/ios-arm64-simulator/install/lib/libplanegcs.a" \
    -headers "$BUILD_ROOT/ios-arm64-simulator/install/include" \
    -output "$out"
  echo "Wrote $out"
}

STAGE="${1:-all}"

case "$STAGE" in
  macos-arm64)
    compile_platform macos-arm64 "" "" ;;
  ios-arm64)
    compile_platform ios-arm64 iphoneos arm64 ;;
  ios-arm64-simulator)
    compile_platform ios-arm64-simulator iphonesimulator arm64 ;;
  xcframework)
    make_xcframework ;;
  all)
    compile_platform macos-arm64 "" ""
    compile_platform ios-arm64 iphoneos arm64
    compile_platform ios-arm64-simulator iphonesimulator arm64
    make_xcframework ;;
  *)
    echo "usage: $0 [macos-arm64|ios-arm64|ios-arm64-simulator|xcframework|all]" >&2
    exit 1 ;;
esac
