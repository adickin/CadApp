# Changelog

All notable changes to this project are recorded here, newest first. Loosely
follows [Keep a Changelog](https://keepachangelog.com/); grouped by roadmap
phase (see `ROADMAP.md`) rather than by release, since this project doesn't
have releases yet.

## [Unreleased] — Phase 1 validation gate closed; OCCT version locked in

### Decided
- **Phase 1 validation gate: closed.** Adam confirmed the on-device manual
  test — built, installed, launched, and exported STEP/STL on a physical
  device — with export producing a file as the accepted bar for now
  ("the fact that it exports is all I care about atm"). Two threads stay
  explicitly open, not resolved: opening the exported `.step` in FreeCAD/
  Fusion 360 to check fidelity (deferred, Adam will check later), and the
  same physical test specifically on an iPad (only iPhone tested so far;
  not blocking, since iPad/iPhone share the validated binary and code
  paths). Phase 2 is unblocked.
- **OCCT version pin: locked in.** `V8_0_1` confirmed by Adam, no longer
  just a default. A future version bump is a deliberate, scoped decision —
  it needs re-validating the toolkit-name/API deviations already logged
  below (Data Exchange toolkit renames, the `BRepPrimAPI_MakeBox` timing
  bug) against whatever version replaces it.
- All three Phase 0 "open decisions" (file extension, app license, OCCT
  version) are now resolved.

## [Unreleased] — Platform target: ship on iOS + iPadOS, shared UI

### Changed
- **Decision:** ship on both iPhone and iPad going forward, sharing one UI
  and one interaction codebase rather than a separate iPhone build.
  `cad-app-design.md` updated: title, target line, §1 Goals, new §7.6
  ("Devices without a Pencil"), §11 risks (two new rows), §15 open question
  #7 (minimum supported iPhone, left open on purpose). `ROADMAP.md` gained a
  "Platform target" section explaining the decision and folded the
  finger-only interaction fallback into Phase 4 as required scope, not a
  deferred nice-to-have. iPad + Pencil remains the primary, flagship
  experience and the formal §1 success-criterion gate (Phase 7); iPhone is a
  secondary parity check.
- `project.yml`: `TARGETED_DEVICE_FAMILY` is now `"1,2"` permanently (was
  `"2"`, iPad-only). Landscape-only orientation now applies via a single
  non-suffixed `INFOPLIST_KEY_UISupportedInterfaceOrientations` — tried
  idiom-suffixed keys (`~ipad`/`~iphone`) first, but `GENERATE_INFOPLIST_FILE`
  silently dropped them (verified via `plutil` on the built Info.plist: no
  orientation key at all showed up). A single key is correct here anyway
  since both idioms want the same restriction.

### Verified
- Builds successfully for both an iPad and an iPhone simulator with the
  widened device family.
- Landscape-only restriction actually takes effect on iPhone: confirmed by
  screenshot showing the app's UI rotated into landscape within the
  simulator's (unrotated) portrait hardware framebuffer — the rotated text
  labels are the proof, not a rendering bug.
- Same `ContentView`/`MetalView` code renders sensibly at iPhone dimensions
  with no per-idiom UI branching, per the "keep the UI the same" intent.

## [Unreleased] — Phase 1: on-device smoke test on Adam's iPhone

### Added
- `project.yml`: `CODE_SIGN_STYLE: Automatic` + `DEVELOPMENT_TEAM: S2S63V4EZ9`,
  needed for any physical-device build (iPad included) going forward.

### Verified
- Built, installed, and launched successfully on Adam's iPhone (a physical
  device, connected over Wi-Fi via `devicectl`) — confirmed the process
  stays running post-launch (no immediate crash). This was a one-off
  temporary widen of `TARGETED_DEVICE_FAMILY` to `"1,2"` for the test build
  only; the committed `project.yml` stays iPad-only (`"2"`) per
  cad-app-design.md's target. Real iPad hardware still hasn't been tested —
  this only confirms the OCCT xcframework's device (arm64, non-simulator)
  slice links and runs correctly on real hardware, which iPad and iPhone
  share, and rules out any code-signing/provisioning problems for physical
  deployment going forward.

## [Unreleased] — Phase 1: Tracer bullet (implemented, pending on-device validation)

### Added
- `Vendor/build-occt.sh`: builds OCCT for macOS arm64 (native) + iOS device
  arm64 + iOS simulator arm64, each trimmed to the toolkits in
  cad-app-design.md §4.1, merged into one `libOCCTKernel.a` per platform and
  packaged as `Vendor/OCCT.xcframework` (gitignored build output; the script
  is the checked-in artifact per §4.2).
- `Packages/CadKernel`: local SwiftPM package.
  - `COCCTBridge` (C/Objective-C++ target): `KernelBridge.h`/`.mm` — the
    hand-written C API from §4.3 (`k_make_box`, `k_fillet_all_edges`,
    `k_tessellate`, `k_export_step`, `k_export_stl`, `k_release_shape`),
    linked against the OCCT xcframework as a binaryTarget.
  - `CadKernel` (Swift target): `Shape`, `Mesh`, `KernelError` wrapping the C
    API; `Document`/`Node`/`Operation` (Phase 1 scope: box + fillet only);
    `Evaluator` (straight re-evaluate, no memoization yet).
  - `CadKernelTests`: 7 tests, all passing headlessly via `swift test` on
    macOS — document JSON round-trip, box→fillet→tessellate→STEP/STL export,
    and an excessive-fillet-radius failure case. This is the automated half
    of the design doc's M1 go/no-go gate.
- `App/CadApp`: SwiftUI app target (iPad-only). Metal renderer
  (tessellate→`MTLBuffer`→draw, flat shading via screen-space derivatives,
  finger-only turntable camera per §7.1), `ContentView` with typed numeric
  fields for box size and fillet radius (§7.5), STEP/STL export via the
  system share sheet.
- `project.yml` (xcodegen spec, source of truth for the generated
  `CadApp.xcodeproj`, which is gitignored) and `README.md` with build steps.

### Verified
- Full app builds and runs on an iPad Pro 11" (M4) simulator: a filleted
  40×30×20mm box renders correctly via the real OCCT→Metal pipeline, with
  working typed parameter fields.
- `swift test` in `Packages/CadKernel`: 7/7 passing, headless, no
  device/simulator/CI needed.

### Notes / deviations from the design doc found while building
- OCCT 8.x (pinned version `V8_0_1`) renamed the Data Exchange toolkits
  §4.1's table lists under 7.x names —
  `TKSTEPBase`/`TKSTEP`/`TKSTEPAttr`/`TKSTEP209`/`TKSTL` collapsed into
  `TKDE` + `TKDESTEP`/`TKDESTL`. `TKXSBase` unchanged.
  `Vendor/build-occt.sh` uses the current names.
- `BRepPrimAPI_MakeBox`'s constructor doesn't build the shape —
  `Done()`/`IsDone()` isn't set until `.Build()` runs. Caught by
  `CadKernelTests`, not by inspection; exactly the failure mode §4.4's
  "every kernel call is a fallible transaction" discipline exists for.
- `typedef struct KShape KShape;` (an intentionally-opaque C struct) imports
  into Swift as `OpaquePointer`, not `UnsafeMutablePointer<KShape>` — same
  convention as `sqlite3*`. `KShape` itself isn't a nameable Swift type.
- Xcode 26's Metal compiler is a separately-downloaded component
  (`xcodebuild -downloadComponent MetalToolchain`, ~690MB) — not bundled by
  default.
- OCCT's own build system degrades gracefully when a module is disabled
  (e.g. `TKXCAF` is silently skipped when `ApplicationFramework` is off,
  rather than a hard configure error) — the trimmed-module build worked on
  the first real attempt, which was the main source of budgeted risk in
  §4.2's "budget a full week."

### Not yet done
- On-device validation (ROADMAP.md's Phase 1 validation gate, manual half):
  running on a physical iPad, and opening the exported `.step` in FreeCAD or
  Fusion 360 to confirm selectable faces and measurable geometry. This
  environment has neither a physical iPad nor CAD software installed.
- Touch-testing the camera gestures (orbit/pan/zoom) on a physical device —
  wired and confirmed *not to crash* in the simulator, but simulator mouse
  input doesn't exercise real multi-touch.

## [Unreleased] — Phase 0: Repo & toolchain bootstrap

### Added
- Initialized this directory as a git repository, no remote.
- `.gitignore` for Xcode/SwiftPM/CMake build output and `.xcframework`
  artifacts (build outputs are never committed — only the build script that
  produces them, per the design doc §4.2).
- Vendored OCCT as a git submodule at `Vendor/OCCT`, pinned to release tag
  `V8_0_1` on a local branch `ipad-build`, so any iOS-build patches we make
  are tracked and publishable (required by LGPL-2.1, §13 of the design doc).
- `ROADMAP.md`: validated `cad-app-design.md` and sequenced it into phases,
  restructuring the design doc's M0–M7 milestones (bottom-up, full-layer
  build) into a Phase 1 tracer bullet (thin end-to-end slice: OCCT build → C
  bridge → minimal document model → minimal Metal renderer → minimal SwiftUI
  shell → STEP/STL export) validated on-device before the remaining phases
  build out sketching, full operations, failure UX, and renderer polish in
  depth.
- This changelog.

### Decided
- Document file extension: `.icad`. Full UTI registration (Info.plist
  exported type, icon, `conforms-to`, `UIDocumentBrowserViewController`
  document types) stays deferred to Phase 6; only the extension string was
  needed now, for Phase 1's document JSON round-trip tests.
- App license: Apache-2.0 (`LICENSE` added at repo root). Chosen over LGPL
  for the app's own code — LGPL's relink/reverse-engineering obligations
  are meant for libraries and add nothing here, since planegcs's
  plain-LGPL obligation is already satisfied by publishing full app source
  regardless of that source's own license.

### Notes
- One open decision still flagged for review: OCCT version pin
  confirmation (`V8_0_1`). See "Open decisions" at the bottom of
  `ROADMAP.md`.
