#!/usr/bin/env bash
set -euo pipefail

# Builds the minimal OCCT toolkit set CadApp actually links (see
# cad-app-design.md SS4.1) for macOS (native — used to run the kernel-bridge
# XCTest suite headlessly, no device/simulator needed) and iOS device +
# simulator (arm64 only — the design doc targets Apple Silicon iPads
# exclusively), then merges the required per-toolkit static libraries into a
# single libOCCTKernel.a per platform/arch and packages all three slices into
# one Vendor/OCCT.xcframework for the CadKernel SwiftPM package to consume as
# a binaryTarget.
#
# This is the script vendored per cad-app-design.md SS4.2 ("vendor the build
# script in-repo — this will not be reproducible from memory in six months").
#
# Usage: Vendor/build-occt.sh [macos-arm64|ios-arm64|ios-arm64-simulator|xcframework|all]
# Re-run with a single stage name to iterate on just that platform/step.
#
# Requires: cmake, ninja, Xcode command-line tools (xcrun, xcodebuild, libtool).

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
OCCT_SRC="$REPO_ROOT/Vendor/OCCT"
BUILD_ROOT="$REPO_ROOT/Vendor/OCCT-build"
IOS_DEPLOYMENT_TARGET="17.0"
JOBS="$(getconf _NPROCESSORS_ONLN)"

# Toolkits actually linked into the app (cad-app-design.md SS4.1). Note:
# OCCT 8.x renamed the Data Exchange toolkits the design doc's table lists
# under 7.x names — TKSTEPBase/TKSTEP/TKSTEPAttr/TKSTEP209/TKSTL collapsed
# into TKDE + TKDESTEP/TKDESTL. TKXSBase is unchanged. We're pinned to 8.0.1
# (see ROADMAP.md), so this list uses the current names.
TOOLKITS=(
  TKernel TKMath
  TKG2d TKG3d TKGeomBase TKBRep
  TKGeomAlgo TKTopAlgo TKPrim TKBO TKBool TKFillet TKOffset TKShHealing TKMesh
  TKXSBase TKDE TKDESTEP TKDESTL
  # HANDOFF 6.4.8 / 6.6 (2026-11-30): STEP with names and colours goes
  # through an XCAF document (TKXCAF and the OCAF layers under it -- the
  # visualization toolkits are there only because TKXCAF's XCAFPrs needs
  # their types; nothing draws with them); OBJ / PLY export (TKRWMesh,
  # TKDEOBJ, TKDEPLY); holes and threads (TKFeat, TKHelix). Already built by
  # the stages above -- `$0 xcframework` re-merges without rebuilding.
  TKCDF TKLCAF TKCAF TKVCAF TKService TKHLR TKV3d TKXCAF
  TKRWMesh TKDEOBJ TKDEPLY TKFeat TKHelix
)

# Module-level flags shared by every platform. DataExchange/ModelingAlgorithms
# also produce toolkits we don't want (TKXCAF, TKFeat, TKHLR, ...); those are
# left OFF at the module level where possible and simply excluded from
# TOOLKITS/merge_toolkits otherwise — OCCT's build already skips toolkits
# whose dependencies (e.g. ApplicationFramework, for TKXCAF) are disabled
# rather than hard-failing, confirmed during the macOS configure step.
common_cmake_args() {
  local install_dir="$1"
  echo \
    -D CMAKE_BUILD_TYPE=Release \
    -D BUILD_LIBRARY_TYPE=Static \
    -D INSTALL_DIR="$install_dir" \
    -D BUILD_MODULE_FoundationClasses=ON \
    -D BUILD_MODULE_ModelingData=ON \
    -D BUILD_MODULE_ModelingAlgorithms=ON \
    -D BUILD_MODULE_DataExchange=ON \
    -D BUILD_MODULE_Visualization=OFF \
    -D BUILD_MODULE_ApplicationFramework=OFF \
    -D BUILD_MODULE_Draw=OFF \
    -D USE_FREETYPE=OFF \
    -D USE_TBB=OFF \
    -D USE_RAPIDJSON=OFF \
    -D BUILD_DOC_Overview=OFF
}

configure_and_build() {
  local platform="$1" system_name="$2" sysroot="$3" arch="$4"
  local build_dir="$BUILD_ROOT/$platform"
  local install_dir="$build_dir/install"
  mkdir -p "$build_dir"

  local extra_args=()
  if [[ "$system_name" != "native" ]]; then
    extra_args+=(
      -D CMAKE_SYSTEM_NAME="$system_name"
      -D CMAKE_OSX_ARCHITECTURES="$arch"
      -D CMAKE_OSX_DEPLOYMENT_TARGET="$IOS_DEPLOYMENT_TARGET"
      -D CMAKE_OSX_SYSROOT="$sysroot"
      -D CMAKE_C_USE_RESPONSE_FILE_FOR_OBJECTS=OFF
      -D CMAKE_CXX_USE_RESPONSE_FILE_FOR_OBJECTS=OFF
    )
  fi

  # shellcheck disable=SC2046
  cmake -G Ninja $(common_cmake_args "$install_dir") "${extra_args[@]}" \
    -S "$OCCT_SRC" -B "$build_dir"
  cmake --build "$build_dir" --target install -j "$JOBS"
}

merge_toolkits() {
  local platform="$1"
  local install_dir="$BUILD_ROOT/$platform/install"
  local out_dir="$BUILD_ROOT/merged/$platform"
  local libs=()
  for tk in "${TOOLKITS[@]}"; do
    local lib="$install_dir/lib/lib${tk}.a"
    if [[ ! -f "$lib" ]]; then
      echo "warning: $lib not found — check TOOLKITS list against this OCCT version" >&2
      continue
    fi
    libs+=("$lib")
  done
  mkdir -p "$out_dir"
  libtool -static -o "$out_dir/libOCCTKernel.a" "${libs[@]}"
  echo "Merged $((${#libs[@]})) toolkits -> $out_dir/libOCCTKernel.a"
}

make_xcframework() {
  local out="$REPO_ROOT/Vendor/OCCT.xcframework"
  rm -rf "$out"
  xcodebuild -create-xcframework \
    -library "$BUILD_ROOT/merged/macos-arm64/libOCCTKernel.a" \
    -headers "$BUILD_ROOT/macos-arm64/install/include/opencascade" \
    -library "$BUILD_ROOT/merged/ios-arm64/libOCCTKernel.a" \
    -headers "$BUILD_ROOT/ios-arm64/install/include/opencascade" \
    -library "$BUILD_ROOT/merged/ios-arm64-simulator/libOCCTKernel.a" \
    -headers "$BUILD_ROOT/ios-arm64-simulator/install/include/opencascade" \
    -output "$out"
  echo "Wrote $out"
}

STAGE="${1:-all}"

case "$STAGE" in
  macos-arm64)
    configure_and_build macos-arm64 native "" "" ;;
  ios-arm64)
    configure_and_build ios-arm64 iOS "$(xcrun --sdk iphoneos --show-sdk-path)" arm64 ;;
  ios-arm64-simulator)
    configure_and_build ios-arm64-simulator iOS "$(xcrun --sdk iphonesimulator --show-sdk-path)" arm64 ;;
  xcframework)
    merge_toolkits macos-arm64
    merge_toolkits ios-arm64
    merge_toolkits ios-arm64-simulator
    make_xcframework ;;
  all)
    configure_and_build macos-arm64 native "" ""
    configure_and_build ios-arm64 iOS "$(xcrun --sdk iphoneos --show-sdk-path)" arm64
    configure_and_build ios-arm64-simulator iOS "$(xcrun --sdk iphonesimulator --show-sdk-path)" arm64
    merge_toolkits macos-arm64
    merge_toolkits ios-arm64
    merge_toolkits ios-arm64-simulator
    make_xcframework ;;
  *)
    echo "usage: $0 [macos-arm64|ios-arm64|ios-arm64-simulator|xcframework|all]" >&2
    exit 1 ;;
esac
