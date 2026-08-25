# Changelog

All notable changes to this project are recorded here, newest first. Loosely
follows [Keep a Changelog](https://keepachangelog.com/); grouped by roadmap
phase (see `ROADMAP.md`) rather than by release, since this project doesn't
have releases yet.

## [Unreleased] — Phase 5: Full operations & failure UX (implemented, pending on-device validation)

### Added
- `Packages/CadKernel/Sources/COCCTBridge/KernelBridge.mm`/`.h`:
  `k_fillet_edges`/`k_chamfer_edges` append a heuristic, hedged diagnosis to
  their failure message (`appendFilletChamferDiagnosis` — oversized-radius
  and converging-edges-at-a-vertex checks, via a new vertex→edge adjacency
  map and a new `GCPnts_AbscissaPoint`-based edge-length helper). `k_boolean`
  gains a `fuzzyValue` parameter (`SetFuzzyValue`, via the
  default-constructor + `SetArguments`/`SetTools` split the two-shape
  constructors' internal auto-`Build()` otherwise prevents) and a
  `BRepExtrema_DistShapeShape`-based "faces are nearly touching" hint on
  failure. New `k_max_tolerance`/`k_fix_shape` (`BRep_Tool::Tolerance` walk +
  `ShapeFix_Shape` wrapper, cad-app-design.md SS8.2).
- `Shape.swift`: `boolean(_:target:tool:)` is now a fuzzy-retry-ladder
  wrapper (0 → 1e-6 → 1e-5 → 1e-4, cad-app-design.md SS8.1) returning which
  value succeeded; new `maxTolerance`/`fixed()`.
- `Evaluator.swift`: `EvaluationResult.diagnostics: [NodeID: String]`, a
  soft-warning channel distinct from hard failures — populated when a
  boolean needed a coarser fuzzy value, or a shape's tolerance crosses the
  new `Evaluator.toleranceWarningThreshold` (0.01mm), gated by a new
  `Operation.canInflateTolerance` (boolean/fillet/chamfer only).
- `Packages/CadKernel/Sources/CadKernel/FeatureTimeline.swift`: `FeatureStep`
  + a pure `linearize(_ document:) -> [FeatureStep]` reconstructing the
  linear build order from a `Document`'s single tip. Lives in CadKernel, not
  the App target, despite being app-facing — pure logic, headlessly
  testable, and there's no App-level XCTest target to put it in instead.
- `App/CadApp/Document/AppModel.swift`: rewritten around the feature
  timeline (`features`/`stagedBody`, replacing the fixed
  `boxID`/`filletID`/`extrudeNodeID` fields) — box/cylinder primitives,
  sketch extrude/revolve, boolean union/subtract/intersect (staged-body
  combine), and fillet/chamfer (all-edges or a tapped edge via
  `EdgeSelectionMode.tapToSelect` + `JunctionRef.nearPoint`) are all now
  user-appendable. Sketch dimensioning (tap an entity, type an exact
  length/radius via `.distance`/`.radius` constraints) and re-editing an
  already-committed sketch feature (`editSketchFeature`) close the "sketch
  it roughly, then resize precisely" gap Adam flagged directly. Autosave now
  persists/restores the whole `Document`, not two scalar params.
- `App/CadApp/ContentView.swift`: rebuilt around the timeline — a Features
  list (per-step label, inline error/diagnostic, "Try chamfer instead" on a
  failed fillet, delete-last), Add Body, a Staged Body section (preview +
  combine), and a Fillet/Chamfer section.
- 12 new `Packages/CadKernel` tests: fuzzy-ladder order/default, oversized-
  radius and corner-blend heuristic-message content, tolerance/fix
  round-trip, 5 `FeatureTimeline.linearize` fixtures, boolean subtract/
  intersect golden-shape cases, one end-to-end `.boolean` Evaluator case —
  70/70 passing headlessly on macOS.

### Decided
- **Scope expanded beyond the roadmap paragraph, by Adam's explicit
  direction.** Investigation found the kernel/evaluator layer already
  supported extrude/revolve/boolean/chamfer/cylinder in full (Phases 2/4)
  but nothing in the UI exposed them — "wired end-to-end" meant building the
  real feature-timeline UI the design doc's core operation set always
  assumed, not just this phase's failure-UX half. See ROADMAP.md's Phase 5
  section for the full reasoning and the trims that came with it
  (delete-last-only, sketch-only re-edit, no simultaneous staged-body
  display, no angle-chamfer UI).
- **A genuine `IsDone() == false` boolean failure proved unreproducible**
  with simple primitive geometry against this OCCT 8.x build, even at
  near-tangent box/cylinder configurations designed to trigger it — OCCT's
  boolean algorithm is more robust here than cad-app-design.md SS8.1's own
  framing assumes for simple shapes. The fuzzy ladder's mechanism (order,
  default pass-through) is unit-tested; actually watching it engage is left
  to on-device modeling with real geometry, same "feel over correctness"
  pattern already established for hover/inference-quality in prior phases.

### Fixed (found by the build, not by inspection)
- `Operation` (CadKernel) collided with `Foundation.Operation` (`NSOperation`)
  once `AppModel`/`ContentView` started naming the type explicitly in
  function signatures — qualified as `CadKernel.Operation` at the ambiguous
  call sites.
- `AppModel.init()` read `self.features` while `history` (a later stored
  property) was still unassigned — Swift only unlocks full `self` access
  once every stored property has a value, so even reading back an
  already-assigned property earlier in the same initializer is illegal.
  Fixed by building every seed value (`initialFeatures`/`initialSketches`/
  `initialStagedBody`/`seedDocument`) as a local `let` first, the same
  pattern every prior phase's own `init()` already used for exactly this
  reason.

### Verified
- `swift test`: 70/70 passing headlessly (no device/simulator needed).
- Regenerated `CadApp.xcodeproj` via `xcodegen generate` and built the App
  target for the iPad Pro 11" (M4) simulator via `xcodebuild`; installed and
  launched — the default 40×30×20mm/r3 box renders correctly through the new
  feature-timeline path, with the Features/Add Body/Fillet-Chamfer sidebar
  sections all present (screenshot taken during this build). No touch-
  injection tooling was available in this environment to drive an actual
  Add-Cylinder → combine, edge-tap → fillet, or sketch-dimension pass through
  the simulator, so that full interactive checklist is still owed — see
  ROADMAP.md's Phase 5 section. The validation gate is **not** closed on
  this pass.

## [Unreleased] — Phase 4 validation gate closed

### Decided
- **Phase 4 validation gate: closed.** Manual: Adam built, installed, and
  launched on his physical iPhone 14 Pro (via `devicectl`, same device as
  Phases 1–3). "Seems to work" — accepted as validated for now. Phase 5 is
  unblocked.
- **Still genuinely open** (not resolved, just not blocking): everything
  actually exercised so far is the finger-only fallback path (§7.6) — the
  iPhone 14 Pro has no Apple Pencil, so SS7.1's Pencil-draws/fingers-
  navigate routing and hover-before-commit (§7.3) have never fired against
  real sketch geometry. No iPad testing at all yet. Inference-quality feel
  per entity type wasn't specifically part of the confirmation. The
  interactive arc tool, ghosted-glyph reject gesture, and `predictedTouches`
  gaps from the implementation pass are still open too. See ROADMAP.md's
  Phase 4 section for the carried-forward checklist.

## [Unreleased] — Phase 4: Sketching (implemented, pending on-device validation)

### Added
- `Vendor/planegcs` (submodule, Salusoft89's standalone extraction of
  FreeCAD's planegcs solver, pinned `1.2.0`) + `Vendor/eigen` (submodule,
  pinned `5.0.1`). `Vendor/build-planegcs.sh` compiles the 5 real solver
  `.cpp` files directly with `clang++` (no CMake) into
  `Vendor/planegcs.xcframework`, same 3-slice pattern as `build-occt.sh`.
  `Vendor/planegcs-shim`: hand-written `boost::connected_components`/
  `adjacency_list` (union-find backed) and a native `Console.h`, replacing
  the 2 real Boost.Graph algorithms and 1 Emscripten-only header the
  compiled sources actually use (confirmed by grep, not guessed) instead of
  vendoring Boost itself. All of the shim/Eigen/FreeCAD-macro headers get
  bundled into the xcframework's own `Headers/`, not left to a `swift
  build`-only `unsafeFlags -I` fallback (see Fixed).
- `Packages/CadKernel/Sources/CSketchBridge`: new kernel-bridge target
  (`KSketchSystem`/`KSketchResult`, same fallible-transaction conventions as
  `COCCTBridge`) wrapping `GCS::System` — entity/constraint construction via
  a `KPointRef`/`KRadiusEntityRef` tagged-addressing scheme, `k_sketch_solve`
  running `declareUnknowns`/`initSolution`/`solve`/`applySolution` in
  sequence.
- `Packages/CadKernel/Sources/CadKernel`: real `Sketch`/`SketchEntity`/
  `SketchConstraint` (SS5.1/5.3) replacing the Phase 1 placeholder,
  `SketchConstructionHelpers.rectangle`, `SketchSolver` (`Sketch` ->
  `SolvedSketch`), `SketchInference` (SS5.4's 4 rules, pure geometry, no
  solver/kernel involved), `SketchProfileBuilder` (chains a sketch's
  unordered entities into one ordered closed loop by matching *solved*
  endpoint positions). `Datum.localCoordinates(of:)`/`worldPoint(from:)`.
- `Packages/CadKernel/Sources/COCCTBridge`: `k_make_face_from_profile`/
  `k_extrude_face`/`k_revolve_face` — a solved sketch profile to an OCCT
  planar face/solid. `Evaluator`'s `.extrude`/`.revolve` cases are real now
  (were `.notYetImplemented` since Phase 1).
- `App/CadApp`: `AppModel.ToolMode` (line/rectangle/circle) drives a raw-
  `UITouch` sketch tool (`MetalView`'s new `SketchCapableMTKView` —
  `coalescedTouches`, `preciseLocation(in:)`, Pencil-always-wins routing)
  with a new 2-finger `UIRotationGestureRecognizer` taking over orbit while
  a tool is active (SS7.6's finger-only fallback — 1-finger orbit disables,
  2-finger pan/pinch unchanged). `MathUtils.unprojectRay`/`intersectRayPlane`
  turn a screen touch into a sketch-plane point. `Renderer.update(sketchPolylines:)`
  + `Uniforms.isSketch` reuse the existing wide-line edge pipeline to render
  sketch strokes (tinted, kept out of the ID-buffer picking space). An
  extruded sketch becomes a second document root shown instead of the
  box+fillet chain while present (`AppModel.extrudeNodeID`/"Clear
  Extrusion"), riding the existing `DocumentHistory` for undo/redo.
- 26 new tests (`SketchSolverTests`, `SketchInferenceTests`, `DatumTests`,
  plus extrude/revolve/profile cases in `EvaluatorTests`/`KernelBridgeTests`)
  — 58/58 passing headlessly on macOS.

### Decided
- **No Boost dependency, even though planegcs's own sources `#include`
  it.** Grepping the actual compiled sources (not the WASM `bindings.cpp`,
  which isn't compiled) found the real usage was 2 graph algorithms plus one
  dead include — small enough to hand-implement rather than vendor all of
  Boost.Graph's wide transitive dependency footprint for.
- **An arc's start/end are derived, not stored.** `SketchEntity.arc` is
  purely parametric (center/radius/start/end angle); planegcs itself ties an
  arc's start/end points to those via its own ArcRules constraint, so
  storing them as independent `SketchPointID`s would just be a second place
  for the two to drift apart. Referencing "this arc's start point" from a
  constraint uses `SketchPointRef.arcStart`/`.arcEnd` instead of a stored ID.
- **`SketchProfileBuilder` chains by solved position, not shared ID.**
  Handles both a rectangle's structurally-shared corner points and an arc
  tied to a line via an *inferred* coincident constraint (not literal ID
  sharing) the same way, without needing to special-case which kind of
  coincidence produced the match.
- **Extrude builds locally then places; revolve places then builds.**
  Extrude's direction lives in the sketch's own local plane and transforms
  consistently under any rigid datum placement, so it builds-then-places
  like box/cylinder already do. Revolve's axis is a separate world-space
  input (`AxisRef`) not expressible in the sketch's local frame, so it
  places the face onto its datum first and revolves directly in world
  space instead.
- **An extruded sketch replaces the box+fillet display, not adds to it.**
  Combining multiple shapes' meshes for simultaneous display needs
  face/edge-ID-space offsetting to avoid picking collisions — real, but
  more machinery than this pass's actual point (proving sketch -> solve ->
  extrude -> render end to end). `AppModel.displayNodeID` toggles instead;
  the box+fillet chain stays live underneath, unevaluated for display,
  so "Clear Extrusion" has something to fall back to.
- **Scoped down from the phase's original description, explicitly:** no
  interactive arc-drawing tool (the arc *type* is fully implemented/tested
  end to end, just not its drag-to-draw UI gesture), no ghosted-glyph
  accept/reject (inference auto-commits on lift instead), `predictedTouches`
  unused (nothing renders a live ink trail to hide latency for yet), sketch
  entities aren't part of ID-buffer picking. See ROADMAP.md's Phase 4
  section for the full list and reasoning.

### Fixed (found by tests/build, not by inspection)
- **A driving constraint's target value was wired into `declareUnknowns` as
  a free unknown instead of a fixed constant.** `addConstraintCircleRadius`
  etc. are literally `addConstraintEqual(entityParam, target)` in planegcs —
  with `target` *also* registered as a solver unknown, the system satisfied
  e.g. "radius = 8" by moving the *target* down to the geometry's existing
  radius instead of moving the geometry to 8, silently, with no error. Only
  caught because `SketchSolverTests` asserted the actual solved radius
  rather than just checking `status == .success`. Fixed by a separate
  `newConstant` (stable storage, not registered in `unknowns`) alongside
  `newParam` in `SketchBridge.mm`.
- **Xcode's SwiftPM package integration doesn't honor a target's
  `unsafeFlags -I` cxxSettings the way plain `swift build` does.**
  `CSketchBridge` built clean via `swift test` (58/58) but failed via
  `xcodebuild` with `Geo.h: 'boost/math/constants/constants.hpp' file not
  found` — the shim/Eigen headers were only reachable via the unsafe-flag
  fallback, which Xcode's package-integration build apparently drops for a
  *consumer* target (`CadKernel`) importing another target's (`CSketchBridge`'s)
  module, even though the same flags work compiling `CSketchBridge` itself
  directly. Fixed by bundling those headers into `planegcs.xcframework`'s
  own `Headers/` (`Vendor/build-planegcs.sh`), the same auto-propagation
  path OCCT's headers already use — not by trusting the fallback flag.

### Verified
- `swift test`: 58/58 passing headlessly on macOS (no device/simulator
  needed for any of the above — matches every prior phase's automated bar).
- Built for the iPad Pro 11" (M4) simulator via `xcodebuild`; installed and
  launched via `simctl` — the existing box+fillet demo renders with no
  regression (screenshot taken during this build) and the new "Sketch"
  panel is present. No touch-injection tooling was available in this
  environment to drive an actual draw/extrude pass through the simulator,
  so the manual on-device checklist (inference feel, finger-fallback feel,
  hover-with-Pencil, smallest-supported-iPhone) is still fully owed — see
  ROADMAP.md's Phase 4 section. The validation gate is **not** closed on
  this pass.

## [Unreleased] — Phase 3 validation gate closed

### Decided
- **Phase 3 validation gate: closed.** Manual: Adam built, installed, and
  launched on his physical iPhone 14 Pro (via `devicectl`). "Yep, worked as
  far as I can tell." Phase 4 is unblocked.
- **Still genuinely open** (not resolved, just not blocking): hover-before-
  commit (§7.3) has never actually fired, since the iPhone 14 Pro has no
  Apple Pencil — only tap-select has been exercised on device. No iPad
  testing at all yet. And whether the rim-shading silhouette effect reads
  as an outline (vs. just shading) on a real curved surface hasn't been
  specifically judged. See ROADMAP.md's Phase 3 section for the carried-
  forward checklist.

## [Unreleased] — Phase 3: Renderer completion

### Added
- `Packages/CadKernel/Sources/COCCTBridge`: `k_tessellate` now tags every
  vertex with its owning face's index (`KMeshOut.faceIds`), and a new
  `k_edge_polylines`/`k_free_edge_polylines` pulls each edge's polyline from
  `BRep_Tool::PolygonOnTriangulation` against one adjacent face's
  triangulation (§6.1 — "the single biggest visual-quality lever"),
  falling back to direct curve sampling for the rare edge with no such
  polygon. Both use the same deterministic face/edge enumeration as every
  other bridge function.
- `Packages/CadKernel/Sources/CadKernel`: `Mesh.faceIds`, new
  `EdgePolylines`/`EdgePolylines.Polyline`, `Shape.edgePolylines(deflection:)`.
- `App/CadApp/Rendering`: `Renderer`/`Shaders.metal` rewritten with MRT face
  + edge pipelines sharing one depth attachment and a second `r32Uint`
  color attachment (the ID buffer, §6.2's "picking is a single texel
  read"). Faces render with per-vertex face ids (flat-interpolated); edges
  render as vertex-shader-expanded screen-space quads (§6.2's wide-line
  requirement — Metal has no line width) with a small clip-space z-nudge to
  win depth ties against the coincident face triangle. `Renderer.pick(at:viewSize:)`
  decodes the ID texel (0 = background, low bits = face id + 1, top bit set
  = edge id + 1) from a `storageModeShared` texture gated by an
  `idTextureReady` flag flipped in the frame's completion handler.
  `Renderer.onDistanceChanged` drives adaptive tessellation
  (`AppModel.updateAdaptiveTessellation`, deflection clamped 0.02–0.5mm,
  re-tessellates off-main-thread on a >20% relative change).
- `MetalView` adds `UITapGestureRecognizer` (finger tap-select) and
  `UIHoverGestureRecognizer` (Pencil/pointer hover-highlight, §7.3) beside
  the existing camera-only pan/pinch recognizers. `AppModel.selectionLabel`
  and `ContentView`'s new "Selection" row surface what was picked (e.g.
  "Edge 7") as a manual-testing signal only.
- 5 new `KernelBridgeTests` cases covering the new face-id/edge-polyline
  bridge surface — 32/32 tests passing headlessly on macOS.

### Decided
- **Silhouette edges are a fragment-shader rim effect, not new geometry.**
  `fragment_main` darkens fragments whose per-triangle flat normal is
  near-perpendicular to the view direction — exactly where a cylinder's
  rounded side needs an outline it has no BREP edge for. A separate
  silhouette-geometry pass would need a new kernel-bridge surface (shared
  mesh-edge adjacency + per-triangle normals, recomputed every camera move)
  for the same readability win; the rim effect gets there with no bridge
  changes at all. Revisit only if manual testing shows the rim reads as
  shading rather than outline.
- **Picking is wired into the UI, not into documents.** Tap-select and
  hover both work and report a valid `Shape`-API edge/face index, but
  nothing consumes that index yet (no fillet-on-selected-edge, no sketch
  entity). That wiring is Phase 5's "full operations" scope.
- **Hover uses `UIHoverGestureRecognizer`, not raw `UITouch`.** §7.2's
  `coalescedTouches`/`predictedTouches`/touch-type-based finger-vs-Pencil
  routing is real ink/sketch input plumbing and stays Phase 4 scope, once
  there's sketch geometry for it to matter to. `UIHoverGestureRecognizer`
  is a coarser, separate iPadOS API (pointer/Pencil proximity only) that's
  sufficient to exercise §7.3's hover-highlight now.

### Fixed (found by the build, not by inspection)
- Three Swift 6 strict-concurrency errors surfaced building the App target
  for the first time this phase (the `CadApp` target isn't covered by
  `swift test`, which only builds the `CadKernel` package): a command-buffer
  completion handler's `[weak self]` capture racing against a nested
  `DispatchQueue.main.async` closure, and `Renderer`/`MetalView.Coordinator`
  needing `@MainActor` since both are only ever touched from the main
  thread via SwiftUI/MTKView/UIKit gesture callbacks. None were logic bugs
  — all isolation annotations, fixed by marking both types `@MainActor` and
  hopping via `Task { @MainActor in ... }` instead of nesting dispatch
  closures.
- Hand-verified (via a throwaway `swift -` REPL check, not assumption) that
  `SIMD3<Float>`'s Swift memory layout is size=16/stride=16/align=16, not
  the naively-expected size=12 — meaning `MemoryLayout<SomeStruct>.offset(of:)`-equivalent
  hand-computed vertex-attribute offsets using `MemoryLayout<SIMD3<Float>>.stride`
  (not `.size`) as the per-field spacing are correct. Worth knowing before
  hand-rolling any more interleaved Metal vertex buffers.

### Verified
- Built for the iPad Pro 11" (M4) simulator via `xcodebuild` (arm64,
  matching the OCCT xcframework's simulator slice — an `x86_64` destination
  fails to link since that slice was never built, per Phase 1's toolkit
  notes). Installed and launched: the default 40×30×20mm/r3 box renders
  with clean wide-line edges visible on the fillets (screenshot taken
  during this build), confirming the MRT pipeline, interleaved vertex
  buffers, and the hand-verified struct layouts above are correct end to
  end, not just compiling. Picking/hover feel itself — the part that
  actually needs a finger and a Pencil — is still open; see ROADMAP.md's
  Phase 3 on-device checklist.

## [Unreleased] — Phase 2 validation gate closed

### Decided
- **Phase 2 validation gate: closed.** Automated: 29/29 `swift test` passing
  (headless, macOS). Manual: Adam built, installed, and hand-tested the app
  on his physical iPhone (14 Pro, via `devicectl`) — changed box/fillet
  parameters, exercised Undo/Redo, exported a file. "Yep it worked." Phase 3
  is unblocked.
- Along the way, `ContentView`'s sidebar was made scrollable
  (`ScrollView` wrapping the parameter/button `VStack`) — on a small screen
  in landscape, the fixed-width sidebar's content (box fields, fillet field,
  Undo/Redo, export buttons) could exceed the available height and clip the
  lower controls.

## [Unreleased] — Phase 2: Document model & evaluator

### Added
- `Packages/CadKernel/Sources/CadKernel`: the real multi-root DAG `Document`
  (§3.1), full `Operation` enum (§3.3, minus backlog-only `shell`),
  `JunctionRef`/`EdgeFilter` (§3.4), `Datum`/`Sketch`/`Matrix4`/`Point3`
  support types, `JunctionResolver`, and `DocumentHistory` (undo/redo with
  drag-coalescing support, §10). `Evaluator` rewritten as an actor with
  Merkle-style content-hash memoization (§4.6) — was a stateless
  re-evaluate-everything `enum` in Phase 1.
- `Packages/CadKernel/Sources/COCCTBridge`: `k_make_cylinder`,
  `k_transform_shape` (general affine, also backs box/cylinder datum
  placement), `k_boolean` (with mandatory `ShapeUpgrade_UnifySameDomain`,
  §4.4 step 4), edge-query functions for every `EdgeFilter` case
  (convexity, parallel-to, nearest-to-point, tangent-chain), `k_fillet_edges`/
  `k_chamfer_edges` on explicit edge-index lists (replacing Phase 1's
  all-edges-only `k_fillet_all_edges`).
- `App/CadApp`: `AppModel` now runs through the real `Document`/`Evaluator`/
  `DocumentHistory` stack (async evaluation off the main thread) instead of
  Phase 1's synchronous rebuild-the-chain shortcut; autosaves to a sandboxed
  `Autosave.icad` after every evaluation and restores parameter values on
  next launch. `ContentView` gained Undo/Redo buttons.
- 21 new tests (`EvaluatorTests`, `DocumentHistoryTests`,
  `JunctionResolutionTests`, expanded `KernelBridgeTests`/`DocumentTests`) —
  29/29 passing headlessly on macOS.

### Fixed (found by the test suite, not by inspection)
- Edge enumeration via a plain `TopExp_Explorer` walk double-counted every
  edge (once per adjacent face) — a box reported 24 edges, not 12. Fixed by
  switching to `TopExp::MapShapes` (an indexed map, dedupes by `TShape`
  identity).
- Convexity classification: a cross-product-of-normals approach was
  antisymmetric in face order, and OCCT's per-edge ancestor-face list order
  isn't canonical, so it silently flipped convex/concave for an arbitrary
  subset of edges. A second attempt (probe along the *sum* of the two
  outward normals) was order-independent but structurally wrong — that
  direction always lands in the one quadrant that's empty *by definition*
  of "outward," regardless of actual convexity, so it always said "convex."
  Fixed by probing along the normals' *difference* instead (the "mixed"
  quadrant that actually differs between a 90°-material/convex and a
  270°-material/concave edge), validated against both a plain box (12/12
  convex) and a two-box "chimney" fixture with genuine concave step edges.

### Notes
- `.between`'s resolution via `BRepAlgoAPI_BooleanOperation::SectionEdges()`
  — flagged as this phase's single highest-uncertainty item when planned —
  worked on the first real attempt once matched back onto the returned
  (post-`UnifySameDomain`) shape by geometric midpoint proximity rather than
  `TopoDS_Shape` identity.
- Two boxes with matching cross-sections, shifted along only one axis, fuse
  into a plain box with *no* surviving seam at all (`UnifySameDomain` merges
  the now-coplanar shared faces away entirely) — not a usable fixture for
  exercising concave-edge/section-edge detection. The "chimney" fixture
  (mismatched footprints) used throughout `JunctionResolutionTests` exists
  because of this.
- `extrude`/`revolve` type-check (full `Operation` enum per §3.3) but throw
  `EvaluationError.notYetImplemented` — no sketch geometry exists until
  Phase 4 vendors planegcs.
- Autosave restores parameter *values* only, not node identity — the
  current two-field UI has nothing that depends on a `NodeID` surviving a
  relaunch. Full Files.app-backed documents with real persistent identity
  are Phase 6 scope.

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
