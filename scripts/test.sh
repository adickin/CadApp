#!/bin/zsh
# Runs CadApp's tests by tier and by area, so a change runs the tests that
# cover it, not the whole UI suite.
#
#   scripts/test.sh kernel [Filter]   CadKernel's swift tests (~1 s)
#   scripts/test.sh app [Class[/test]]...   the app, in-process (AppTests/) -- seconds
#   scripts/test.sh ui [Class[/test]]...    XCUITest (UITests/) -- slow; layout and real gestures only
#   scripts/test.sh <area>            kernel + app tests for one area:
#                                     selection, sketch, tools
#   scripts/test.sh all               everything, UI last
#
# Only one test run per simulator at a time (two collide and fail at random).
# The simulator is the iPhone 17 Pro the UI tests' coordinates were taken on;
# CADAPP_SIM=<udid> picks another (e.g. a second iPhone 17 Pro for app tests
# while UI tests run). See TESTING.md.
set -euo pipefail
cd "${0:A:h}/.."

SIM="id=${CADAPP_SIM:-95C07D11-79C1-4C7E-BC54-A25AB1216F61}"
DD="${CADAPP_DERIVED_DATA:-${TMPDIR:-/tmp}/cadapp-test-dd}"

kernel() {
  (cd Packages/CadKernel && if [[ -n "${1:-}" ]]; then swift test --filter "$1"; else swift test; fi)
}

xctest() { # bundle, then Class[/test] filters
  local bundle=$1; shift
  local only=()
  if (( $# == 0 )); then only=(-only-testing:$bundle); else for f in "$@"; do only+=(-only-testing:$bundle/$f); done; fi
  xcodegen generate -q # picks up added or removed test files
  local log="$DD/last-$bundle.log"
  mkdir -p "$DD"
  if xcodebuild test -project CadApp.xcodeproj -scheme CadApp -destination "$SIM" -derivedDataPath "$DD" \
       "${only[@]}" > "$log" 2>&1; then
    grep -E "Executed [0-9]+ test" "$log" | tail -1
  else
    grep -E " error:|failed \(|XCTAssert|Executed [0-9]+ test" "$log" | grep -v "^\s*$" | tail -40
    echo "full log: $log"
    return 1
  fi
}

case "${1:-}" in
  kernel) shift; kernel "${1:-}" ;;
  app) shift; xctest CadAppTests "$@" ;;
  ui) shift; xctest CadAppUITests "$@" ;;
  selection)
    kernel 'EdgeMidpoint|FaceNaming|JunctionResolution|Selection|BodiesTests'
    xctest CadAppTests ModelSelectionTests ;;
  sketch)
    kernel 'Sketch|Inference|DimensionLayout|ConstraintGlyph'
    xctest CadAppTests SketchTests SketchOnModelTests SketchLayoutTests ;;
  tools)
    kernel 'Evaluator|ModifyTools|PushPull|Move|U12Kernel|CutThrough|Datum|FeatureTimeline'
    xctest CadAppTests ToolTests SketchOnModelTests ;;
  all)
    kernel
    xctest CadAppTests
    xctest CadAppUITests ;;
  *)
    sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'
    exit 2 ;;
esac
