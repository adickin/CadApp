# Roadmap

Source design: [`cad-app-design.md`](./cad-app-design.md). This file sequences
that design into shippable phases. It supersedes the ordering in the design
doc's §14 Milestones (M0–M7) but not the content — every M-number is folded
into a phase below, just resequenced.

## Validation notes on the design doc

The architecture holds up: document-as-source-of-truth, `JunctionRef` instead
of persisted edge indices, a narrow C bridge instead of Swift/C++ interop, and
explicit tolerance-inflation handling are all the right calls, and the doc
already tracks its own risks (§11) and open questions (§15) honestly. Three
things are worth flagging before building starts:

1. **§14's milestones are a bottom-up layered build, not a tracer bullet.**
   M0→M7 finishes the kernel, then the document model, then the renderer, then
   sketching, in full, in sequence. That's a reasonable way to build a mature
   product but a slow way to find out whether the foundational bet (OCCT
   fillets survive on iOS, STEP round-trips cleanly) is even sound. Phase 1
   below reuses M0 and M1 wholesale but takes only thin slices of M2/M3/M6 —
   just enough of the document model, renderer, and export path to get a
   real shape from a real gesture onto a real STEP file — and defers
   sketching (M4) and the full operation/failure-UX set (M5) until after that
   slice is validated on-device.
2. **No testing strategy was specified.** Added one below (per-phase). The
   short version: document model, evaluator, and kernel-bridge logic are pure
   functions and get real XCTest coverage; Pencil/hover/gesture feel does not
   automate and gets a manual checklist per phase instead of being skipped.
3. **A few decisions the doc left open (§15) needed a default to keep moving.**
   Listed under "Open decisions" at the bottom — flagging these for your
   review rather than treating them as settled.

Nothing else in the doc changed. §1–13 and §15 stand as written.

---

## Platform target: iOS + iPadOS

**Decision (2026-08-23):** ship on both iPhone and iPad, sharing one UI and
one interaction codebase — not a separate iPhone build. `cad-app-design.md`
now reflects this (title, target line, §1 Goals, new §7.6, §11 risks, §15
open question #7); this section is the "why" and the practical implications
for the roadmap below.

- **Why now:** the Phase 1 tracer bullet already runs unmodified on a
  physical iPhone (CHANGELOG.md) — the document model, kernel bridge,
  evaluator, and Metal renderer have no iPad-specific assumptions in them.
  The only real gap is the interaction layer, because no iPhone has ever
  supported Apple Pencil.
- **What actually changes:** `project.yml`'s `TARGETED_DEVICE_FAMILY` is
  `"1,2"` (was `"2"`, iPad-only) going forward, plus an iPhone orientation
  key alongside the existing iPad one. The SwiftUI views are unchanged —
  same `ContentView`, same `MetalView` — per the instruction to keep the UI
  identical between the two.
- **What doesn't change:** iPad + Pencil stays the primary, flagship
  experience and the §1 success criterion's formal gate (Phase 7). iPhone
  parity is a secondary check, not a second v1.
- **The one substantive new piece of scope:** a finger-only interaction
  fallback (design doc §7.6) for any device without a Pencil in play —
  every iPhone, and an iPad with none paired. Camera navigation is already
  finger-driven and needs no change; what's missing is tool-mode-gated
  draw/select for one-finger touch, since there's no touch-type signal to
  fall back on the way §7.1 relies on. This lands in **Phase 4**, alongside
  Pencil inference tuning, not before — Phases 2/3/5/6 are input-agnostic
  and need no changes for this.
- **Left open, on purpose:** minimum supported iPhone / screen size (design
  doc §15 open question #7). Settle it empirically once Phase 4's sketch UI
  exists to actually test on a small screen, not by guessing a cutoff now.

---

## Phase 0 — Repo & toolchain bootstrap

- [x] `git init`, no remote.
- [x] `.gitignore` (Xcode/SPM/CMake build output, `.xcframework` artifacts —
      never commit built binaries, only the build script per §4.2).
- [x] OCCT vendored as a submodule at `Vendor/OCCT`, pinned to the `V8_0_1`
      release tag (latest stable, non-RC), on a local branch `ipad-build` so
      any patches we need for the iOS build (§4.2, §13) are tracked and
      publishable — required by LGPL-2.1, not optional.
- [x] `CHANGELOG.md` started.
- [x] Xcode project skeleton — generated via `xcodegen` from `project.yml`
      (the committed source of truth; `CadApp.xcodeproj` itself is
      gitignored). SwiftUI app target + local SwiftPM package `CadKernel`
      (C target `COCCTBridge` + Swift target `CadKernel`).
- [x] Document file extension picked: `.icad` (§3.5 left this TBD). Full UTI
      registration deferred to Phase 6 — see Open decisions.

## Phase 1 — Tracer bullet (walking skeleton) — STATUS: implemented, pending on-device validation

**Goal:** one real gesture, on a real device, produces one real STEP file that
opens cleanly elsewhere — proving every layer in the stack talks to every
other layer before any layer is built out in depth. This is M0 + M1 in full,
plus the thinnest possible slice of M2/M3/M6 — not the full milestones.

1. [x] **OCCT build** (= M0). Built for macOS arm64 (native, used to run
   `CadKernelTests` headlessly) + iOS device arm64 + iOS simulator arm64,
   each with `BUILD_MODULE_Visualization/ApplicationFramework/Draw=OFF`,
   `USE_FREETYPE/TBB/RAPIDJSON=OFF`. Only the toolkits in §4.1's table are
   merged into a single `libOCCTKernel.a` per platform via `libtool -static`,
   then packaged as `Vendor/OCCT.xcframework` (3 slices) via
   `xcodebuild -create-xcframework`. Script vendored at
   `Vendor/build-occt.sh` (stages: `macos-arm64`, `ios-arm64`,
   `ios-arm64-simulator`, `xcframework`, `all`).
   **Deviations found while building, worth knowing:** OCCT 8.x (we're
   pinned to `V8_0_1`) renamed the Data Exchange toolkits §4.1's table lists
   under their 7.x names — `TKSTEPBase`/`TKSTEP`/`TKSTEPAttr`/`TKSTEP209`/
   `TKSTL` collapsed into `TKDE` + `TKDESTEP`/`TKDESTL`; `TKXSBase` is
   unchanged. `Vendor/build-occt.sh`'s `TOOLKITS` list uses the current
   names. Also, OCCT's own `adm/scripts/ios_build.sh` (which exists in the
   submodule and was the starting reference) treats FreeType as mandatory —
   it isn't, once Visualization is off. Took roughly an afternoon end to
   end, not the full week §4.2 budgets — the OCCT CMake build system turned
   out to degrade gracefully when a module is disabled (toolkits with
   unmet deps like `TKXCAF` are silently skipped, not hard errors), which
   was the main source of budgeted risk.
2. [x] **C bridge skeleton** (= M0/M1). `Packages/CadKernel/Sources/COCCTBridge`:
   `k_make_box`, `k_fillet_all_edges`, `k_tessellate`, `k_export_step`,
   `k_export_stl`, `k_release_shape` per §4.3. Opaque pointers only (Swift
   sees `KShape` only as `OpaquePointer`, same convention as `sqlite3*` —
   it's never given a full definition, by design). Phase 1 shortcut:
   fillet takes `EdgeFilter.all` only, not a full `JunctionRef` — that needs
   a document graph to resolve against, which is Phase 2.
   **Bug caught by the test suite, not by inspection:** `BRepPrimAPI_MakeBox`'s
   constructor only sets up the wedge — `Done()`/`IsDone()` isn't set until
   `.Build()` (or `.Solid()`) actually runs. First pass checked `IsDone()`
   right after construction and always got `false`. Exactly the kind of
   thing §4.4's "every kernel call is a fallible transaction" discipline
   is for.
3. [x] **Headless kernel spike** (= M1, the design doc's own go/no-go gate).
   `Packages/CadKernel/Tests/CadKernelTests/KernelBridgeTests.swift`: box →
   fillet(all edges) → tessellate → STEP export → STL export, plus an
   excessive-radius-fails-cleanly case exercising the heuristic-diagnosis
   contract. All 7 tests pass headlessly on macOS via `swift test` (no
   device/simulator/CI needed). A 40×30×20mm box filleted at r=3 exports a
   1326-entity STEP file. **Not yet done:** actually opening that STEP file
   in FreeCAD or Fusion 360 to confirm selectable faces/measurable bores —
   this environment has neither installed, so that half of the go/no-go
   gate is still open and needs a human with real CAD software.
4. [x] **Minimal document model** (thin slice of M2).
   `Packages/CadKernel/Sources/CadKernel/Document.swift`: `Document`/`Node`/
   `Operation{.box,.filletAllEdges}`, JSON round-trip tested. Per-node
   dictionary side table (§3.1) deferred to Phase 2 in favor of a plain
   array — see the code comment for why (avoids a `CodingKeyRepresentable`
   conformance for a 2-node chain that doesn't need dictionary lookup yet).
5. [x] **Minimal Metal renderer** (thin slice of M3).
   `App/CadApp/Rendering/`: tessellate → `MTLBuffer` → draw, flat shading
   via screen-space position derivatives (no normal buffer needed yet).
   Turntable camera: one-finger drag orbits, two-finger drag pans, pinch
   zooms (§7.1's finger/Pencil split — nothing to select with Pencil yet,
   but the split is already in place). No picking, no hover, no pulled
   edge polylines — Phase 3. Confirmed rendering correctly on an iPad Pro
   11" (M4) simulator (screenshot taken during this build); gesture
   handling is wired but not yet touch-tested on a physical device.
6. [x] **Minimal SwiftUI shell.** `App/CadApp/ContentView.swift`: box
   width/depth/height + fillet radius as typed numeric fields (§7.5), live
   re-evaluation on change, error message surfaced without clearing the
   view (§8.1's "never lose the user's work" — last-good mesh stays on
   screen if a param produces an invalid shape).
7. [x] **Export** (thin slice of M6). STEP AP242 + binary STL, both via
   `UIActivityViewController` (`App/CadApp/ShareSheet.swift`). Files.app
   integration deferred to Phase 6 as planned.

**Validation gate before continuing to Phase 2:**

- [x] *Automated:* `swift test` in `Packages/CadKernel` — 7/7 passing.
  Covers document JSON round-trip, box→fillet→tessellate,
  BRepCheck_Analyzer validity (implicitly, inside `k_fillet_all_edges`),
  STEP/STL export producing non-trivial files, and the excessive-radius
  failure path.
- [x] *Manual, on an actual device:* accepted by Adam (2026-08-23) —
  built, installed, launched, and exported STEP/STL on a physical device.
  "The fact that it exports is all I care about atm" — the export producing
  a file is the bar for closing this gate; a deeper fidelity check is
  **explicitly deferred, not skipped**:
  - [ ] Opening the exported `.step` in FreeCAD or Fusion 360 to confirm
    selectable faces and measurable geometry — Adam will check this later.
    Until that happens, treat STEP export as "produces a file" rather than
    "produces a *correct* file" — the distinction matters once Phase 5's
    fuzzy-retry-ladder work starts leaning on export fidelity as a signal.
  - [ ] The same smoke test on an actual iPad specifically (only iPhone has
    been physically tested so far) — not blocking, since iPad and iPhone
    share the same binary and code paths validated in Phase 1.

Gate closed — Phase 2 can start. The two sub-items above are real open
threads, not resolved; they're just not blocking anymore by Adam's call.

## Phase 2 — Document model & evaluator (= M2, in full) — STATUS: implemented

Full `Operation` enum (§3.3), `JunctionRef`/`EdgeFilter` resolution (§3.4),
memoized `Evaluator` (§4.6) with per-node dirty-subtree re-evaluation off the
main thread, undo/redo as document-value restoration (§10), autosave on every
committed operation.

1. [x] **Document model rewrite** (`Document.swift`, `Datum.swift`,
   `Sketch.swift`, `Matrix4.swift`, `JunctionRef.swift`, `Operation.swift`).
   Real `[NodeID: Node]`/`roots` multi-root DAG per §3.1, replacing Phase 1's
   array/single-root shortcut. Full `Operation` enum per §3.3 **minus
   `shell`** (backlog per §11, not scheduled — left out of the type
   entirely rather than added dead). `extrude`/`revolve` type-check but
   throw `EvaluationError.notYetImplemented` — no sketch geometry exists
   until Phase 4 vendors planegcs. Three built-in world-plane datums
   (XY/XZ/YZ, fixed IDs) seed every `Document`, per §15 Q5's
   datum-planes-only steer — no general custom-datum UX in v1.
   `Node.inputs` (§3.1 has it stored) is a **computed** property derived
   from `Operation.referencedNodeIDs` instead, to avoid a second place for
   upstream references to drift out of sync with the operation's own
   embedded `NodeID`s.
   **Modeling decision the design doc left open:** `fillet`/`chamfer` has
   no separate "input shape" field beyond `JunctionRef` itself, so
   `.between(a, b)` is resolved as "fuse A and B, then round the seam" in
   one node (see `JunctionResolver`), not a reference to some other node
   that already joined them.
2. [x] **C bridge extensions** (`KernelBridge.h`/`.mm`): `k_make_cylinder`,
   `k_transform_shape` (general affine via `BRepBuilderAPI_GTransform`/
   `gp_GTrsf` — also backs box/cylinder datum placement, no separate
   placement path), `k_boolean` (`BRepAlgoAPI_Fuse`/`Cut`/`Common` +
   mandatory `ShapeUpgrade_UnifySameDomain` per §4.4 step 4), edge-query
   functions backing every `EdgeFilter` case (convexity classification,
   parallel-to, nearest-to-point, tangent-chain walk), `k_fillet_edges`/
   `k_chamfer_edges` on an explicit edge-index list (replacing Phase 1's
   `k_fillet_all_edges` special case).
   **Two real bugs the test suite caught, not inspection:**
   - Edge enumeration via a plain `TopExp_Explorer` walk revisits every
     edge once per adjacent face — a box reported 24 "edges," not 12.
     Fixed by switching to `TopExp::MapShapes` (an indexed map, dedupes by
     `TShape` identity).
   - Convexity classification's first attempt (cross product of the two
     adjacent face normals) is antisymmetric in face order, and
     `TopExp::MapShapesAndAncestors`'s per-edge face list order isn't
     canonical — silently flipped convex/concave for an arbitrary subset
     of edges. Second attempt (probe along the *sum* of the two outward
     normals, ask `BRepClass3d_SolidClassifier` in/out) is order-independent
     but structurally wrong: that probe direction always lands in the one
     quadrant that's empty *by definition* of "outward normal," regardless
     of convexity, so it always said "convex." The fix probes along the
     face normals' *difference* instead — the "mixed" quadrant that
     actually differs between a 90°-material (convex) and 270°-material
     (concave/reflex) edge. Validated by two fixtures: a plain box (must be
     12/12 convex, 0 concave) and a "chimney" — two boxes with mismatched
     footprints unioned, which has genuine concave step edges (a same-
     cross-section box pair degenerates to a plain box with *no* surviving
     seam at all once fused, which is why that shape doesn't work as a
     concave-edge fixture).
   - `.between`'s resolution via `BRepAlgoAPI_BooleanOperation::
     SectionEdges()` — the single highest-uncertainty item flagged when
     this phase was planned — worked on the first real attempt once
     matched back onto the returned (post-`UnifySameDomain`) shape by
     geometric midpoint proximity rather than `TopoDS_Shape` identity.
3. [x] **Swift kernel layer**: `JunctionResolver` (`JunctionRef` →
   concrete edge indices), `Evaluator` rewritten as an **actor** (was a
   stateless Phase 1 `enum`) holding a `[NodeID: (contentHash, Shape)]`
   cache — a Merkle-style content hash per node (own params folded with
   every upstream node's hash) gives dirty-subtree memoization without a
   separate marking pass. `evaluate(_:) async` runs off the main thread by
   construction (actor isolation).
4. [x] **`DocumentHistory`** (`DocumentHistory.swift`): undo/redo over
   `Document` values per §10, with a `beginCoalescing()`/`update(_:)`/
   `endCoalescing()` mode for collapsing a drag into one undo entry — not
   yet exercised by any real gesture (typed fields are still the only UI),
   but the primitive is in place for Phase 4.
5. [x] **Autosave + app wiring** (`AppModel.swift`, `ContentView.swift`):
   `AppModel` now builds the real `Document`, owns a `DocumentHistory`, and
   autosaves JSON (§3.5 settings) to a sandboxed `Autosave.icad` after every
   evaluation, restoring parameter values (not node identity — the two-field
   UI has nothing yet that depends on identity surviving a relaunch) on
   next launch. `ContentView` gained Undo/Redo buttons. Confirmed on an
   iPad Pro 11" (M4) simulator: default 40×30×20mm/r3 box renders correctly
   through the new async evaluator path, and `Autosave.icad` is written to
   the app's sandboxed Documents directory with the expected JSON shape.
6. [x] **Tests**: 21 new tests across `EvaluatorTests` (memoization: cache
   reuse via `Shape` object identity across two `evaluate()` calls, upstream
   changes invalidate downstream, unrelated siblings unaffected),
   `DocumentHistoryTests` (undo/redo round-trip, redo-stack clearing,
   coalescing), `JunctionResolutionTests` (`.convex`/`.concave`/
   `.parallelTo`/`.tangentChainFrom`/`.between` against the box and
   "chimney" fixtures), plus new `KernelBridgeTests` cases (cylinder,
   transform, boolean+section-edges, chamfer) and updated `DocumentTests`
   (every `Operation` case round-trips through JSON). Phase 1's original
   box→fillet→export tests still pass, updated for the new API.

**Validation gate:**

- [x] *Automated:* `swift test` in `Packages/CadKernel` — 29/29 passing,
  headless on macOS, no device needed (same pattern as Phase 1's gate).
- [x] *Manual, on an actual device:* accepted by Adam (2026-08-23) — built,
  installed, and launched on his physical iPhone (a 14 Pro, over
  `devicectl`), then hand-tested there: changed box/fillet parameters,
  Undo/Redo, and export all worked. "Yep it worked."

Gate closed — Phase 3 can start.

## Phase 3 — Renderer completion (= M3, in full) — STATUS: implemented

ID-buffer picking (offscreen R32Uint target), wide-line edge rendering
(vertex-shader quad expansion, not triangle boundaries — §6.1), pulled edge
polylines via `BRep_Tool::PolygonOnTriangulation`, adaptive tessellation on
zoom, silhouette edges, hover highlight (M2+ iPads).

1. [x] **Kernel bridge: per-vertex face ids + pulled edge polylines.**
   `k_tessellate` now tags every vertex with its owning face's index (an
   `enumerateFaces` helper mirroring the existing `enumerateEdges` one), and
   a new `k_edge_polylines` pulls each edge's polyline from
   `BRep_Tool::PolygonOnTriangulation` against one adjacent face's
   triangulation (§6.1's "biggest visual-quality lever"), falling back to
   direct curve sampling for the rare edge with no such polygon (e.g. a
   free edge). Both enumerate faces/edges the same deterministic way every
   other bridge function does, so a picked edge index is already a valid
   `k_fillet_edges` input. 5 new headless tests (face-id-per-triangle
   consistency, box edges pulling straight 2-point polylines, a cylinder's
   cap edges pulling curved multi-point ones).
2. [x] **Renderer: MRT face + edge pipelines.** `Renderer.swift`/
   `Shaders.metal` rewritten with two pipeline states sharing one depth
   attachment and a second `r32Uint` color attachment (the ID buffer) —
   faces render via `vertex_main`/`fragment_main` (per-vertex face id,
   flat-interpolated), edges via `vertex_edge`/`fragment_edge` (screen-space
   quad expansion computed in an aspect-corrected pseudo-pixel space so the
   shader never needs to know Metal's NDC y-orientation, small clip-space
   z-nudge to win depth ties against the coincident face triangle). ID
   texel encoding: 0 = background, low bits = face index + 1, top bit set =
   edge index + 1 — `PickResult` decodes this, `Renderer.pick(at:viewSize:)`
   is the "single texel read" §6.2 asks for, reading a small
   `storageModeShared` texture gated by an `idTextureReady` flag flipped in
   the frame's completion handler (so a pick is always reading a
   fully-GPU-written texture, at most one frame stale).
3. [x] **Adaptive tessellation.** `Renderer.onDistanceChanged` fires (at
   most once/frame, >15% relative change) from `draw(in:)`;
   `AppModel.updateAdaptiveTessellation` maps camera distance to a
   deflection (clamped 0.02–0.5mm) and re-tessellates the cached `Shape`
   off-main-thread on a >20% relative deflection change, publishing new
   `mesh`/`edges` together so they stay in sync.
4. [x] **Picking wired into the UI, not into documents.** `MetalView` adds
   a `UITapGestureRecognizer` (finger tap-select) and a
   `UIHoverGestureRecognizer` (Pencil/pointer hover-highlight, §7.3) beside
   the existing camera-only pan/pinch recognizers, both driving
   `Renderer.pick`. **Deliberately not** §7.2's raw-`UITouch` Pencil
   plumbing (`coalescedTouches`/`predictedTouches`, touch-type-based
   finger-vs-Pencil routing) — that's real ink/sketch input and is Phase
   4's job once there's sketch geometry for it to matter to.
   `AppModel.selectionLabel`/`ContentView`'s new "Selection" row show what
   was picked (e.g. "Edge 7") purely as a manual-testing signal — not
   wired to fillet/chamfer or any other document mutation, which is Phase
   5's "full operations" scope, not this phase's.
5. [x] **Silhouette edges: a rim-shading call, not new geometry.**
   `fragment_main` darkens fragments whose per-triangle flat normal is
   near-perpendicular to the view direction (`uniforms.eye`), which is
   exactly where a cylinder's rounded side needs an outline it has no BREP
   edge for. Chosen over a separate silhouette-geometry pass (which would
   need a new kernel-bridge surface: shared mesh-edge adjacency + per-
   triangle normals, recomputed every camera move) for the same
   readability win at far less machinery. Worth revisiting only if manual
   testing shows the rim reads as shading, not outline.
6. [x] **Compiles and renders.** `swift test` stays green (32/32,
   headless, macOS — covers only the new bridge surface, not the Metal
   code the App target can't reach). The App target itself was built for
   the iPad Pro 11" (M4) simulator via `xcodebuild` (arm64, matching the
   OCCT xcframework's simulator slice) after fixing three Swift 6 strict-
   concurrency errors surfaced by the build (completion-handler actor-
   hopping, `Renderer`/`Coordinator` needing `@MainActor`, one `nonisolated`
   constant) — none were logic bugs, just isolation annotations. Installed
   and launched on that simulator: the default 40×30×20mm/r3 box renders
   with clean wide-line edges visible on the fillets (screenshot taken
   during this build) — a real signal the MRT pipeline, interleaved vertex
   buffers, and the hand-verified Swift/Metal struct layouts are all
   correct, not just compiling.

- [x] *Manual, on an actual device:* accepted by Adam (2026-08-24) — built,
  installed, and launched on his physical iPhone 14 Pro (via `devicectl`,
  same device as Phase 1/2). "Yep, worked as far as I can tell."

**Still genuinely open, not just unblocking-but-unresolved per Adam's call**
(same pattern as Phase 1's gate — closing isn't the same as every checklist
item being struck off):

- [ ] **Hover-before-commit (§7.3) is untested.** The iPhone 14 Pro has no
  Apple Pencil support at all, so `UIHoverGestureRecognizer` has never
  fired against this build — only tap-select has actually been exercised.
  This is the item that matters most, since §7.3 calls hover "the real
  unlock" and it's iPad+Pencil-only by construction. Needs an iPad Pro/Air
  with a hover-capable Pencil specifically, not just "a device."
- [ ] No iPad testing at all yet (same gap Phase 1/2 left open) — picking
  at iPad screen density/aspect, and the wide-line/rim-shading readability
  call, haven't been judged on the flagship target.
- [ ] Whether the rim-shading silhouette effect reads as an outline (vs.
  just shading) on a real curved surface wasn't specifically called out in
  Adam's confirmation — the box he tested has fillets but no large smooth
  face where this would be obvious.

Gate closed — Phase 4 can start. The items above carry forward as real
follow-ups, ideally picked up once Phase 4 puts an iPad+Pencil session in
front of this anyway.

## Phase 4 — Sketching (= M4, in full) — STATUS: implemented

planegcs vendored as a second submodule at `Vendor/planegcs` (added here, not
in Phase 0 — no need to carry it through the tracer bullet). Sketch entities
(line/arc/circle/rectangle), constraint set from §5.3, inference engine
(§5.4: coincident/horizontal/vertical/parallel/tangent snapping with ghosted
glyphs and shake-to-reject), raw `UITouch` Pencil handling (§7.2 —
`coalescedTouches`, `predictedTouches`, explicitly not PencilKit).

**Also in this phase, not deferred:** the finger-only interaction fallback
(§7.6) for iPhone and any Pencil-less iPad — tool-mode-gated one-finger
draw/select, camera navigation moved to two-finger gestures when a tool is
active. This is real scope added by the "ship on iOS + iPadOS" decision
above, not a nice-to-have; it needs its own feel-tuning pass, separate from
Pencil inference tuning, because there's no hover equivalent and touch
selection precision is inherently worse.

This is the design doc's own largest single chunk (3–4 weeks estimated) and
the one most likely to blow its estimate — inference quality is a feel
problem, not a correctness problem, and feel problems don't converge on a
schedule. The finger-only fallback makes this bigger than the original
estimate; budget accordingly rather than squeezing it into the same window.

1. [x] **Vendor planegcs, no Boost needed.** `Vendor/planegcs` (submodule,
   Salusoft89's standalone extraction of FreeCAD's solver, pinned at
   `1.2.0`) + `Vendor/eigen` (submodule, pinned at `5.0.1`, header-only).
   `LibsModule`'s 5 real solver `.cpp` files (`GCS`/`Geo`/`Constraints`/
   `SubSystem`/`qp_eq`) compile natively with no CMake — `Vendor/build-planegcs.sh`
   invokes `clang++` directly per platform/arch, same 3-slice xcframework
   pattern as `build-occt.sh`. Grepping the actual compiled sources (not the
   WASM `bindings.cpp`, which isn't compiled) found real Boost usage was
   just 2 algorithms in `GCS.cpp` (a bipartite-graph connected-components
   partitioning step) plus one dead include — both covered by small
   hand-written shims in `Vendor/planegcs-shim` (a union-find-backed
   `boost::connected_components`/`adjacency_list`, a native `Console.h`
   replacing the Emscripten original) rather than vendoring Boost itself.
   Xcode's SwiftPM package integration doesn't reliably honor a target's
   `unsafeFlags -I` cxxSettings the way plain `swift build` does (found via
   `xcodebuild` failing on a header plain `swift test` compiled fine) — the
   shim/Eigen/FreeCAD-macro headers are bundled straight into
   `planegcs.xcframework`'s own `Headers/`, same auto-propagation path OCCT's
   headers already use, not left to the fallback flag.
2. [x] **CSketchBridge: a second kernel-bridge target, same conventions as
   COCCTBridge.** `Packages/CadKernel/Sources/CSketchBridge` — opaque
   `KSketchSystem*`, `KSketchResult` fallible-transaction struct, a
   `KPointRef`/`KRadiusEntityRef` tagged-union addressing scheme so a
   constraint can reference a free point, a line's endpoint, a circle/arc's
   center, or (since planegcs computes an arc's start/end via its own
   ArcRules constraint rather than storing them as independent unknowns) an
   arc's derived start/end, uniformly. `GCS::System`'s raw `double*` unknowns
   live in a `std::deque<double>` (stable across growth, unlike
   `std::vector`) with a real/driving-vs-constant distinction that mattered:
   a driving constraint's *target* value (radius/distance/angle) must stay a
   fixed constant, not another free unknown — the first cut wired it into
   `declareUnknowns` by mistake and the solver "satisfied" e.g. `radius = 8`
   by moving the target itself down to the geometry's existing radius
   instead of the other way around (silent, no error, wrong answer; caught
   by `SketchSolverTests`, not inspection).
3. [x] **Real `Sketch`/`SketchSolver`/`SketchInference` replacing the Phase
   1 placeholder.** `Sketch` (SS5.1's line/circle/arc — parametric only; an
   arc doesn't store its own start/end, see `SketchEntity.arc`'s doc
   comment) plus `SketchConstraint`'s SS5.3 v1 set (concentric has no
   dedicated planegcs class — it's `.coincident` on two centers).
   `SketchConstructionHelpers.rectangle` builds SS5.1's "four constrained
   lines." `SketchSolver.solve` builds a `KSketchSystem` from a `Sketch` and
   reads solved positions/radii/angles back into a `SolvedSketch`.
   `SketchInference` (SS5.4's four rules) is pure geometry over solved
   positions, no planegcs/OCCT involved, headlessly testable against
   fixed-position fixtures independent of the solver.
4. [x] **Evaluator wiring: extrude/revolve are real.** New
   `KernelBridge` functions (`k_make_face_from_profile`/`k_extrude_face`/
   `k_revolve_face`) turn a solved sketch profile into an OCCT face/solid.
   `SketchProfileBuilder` chains a sketch's unordered entities into one
   ordered closed loop by matching *solved* endpoint positions (not just
   shared `SketchPointID`s) — the same mechanism correctly handles an arc
   whose endpoint was tied to a line via an inferred constraint rather than
   literal ID sharing. `.extrude` builds in the sketch's own local plane
   (symmetric direction = shift back half the distance, then extrude the
   full distance) and places the result via the existing
   `Matrix4.placement(origin:datum:)` + `k_transform_shape` path, same as
   box/cylinder; `.revolve` places the face onto its datum *first* (its axis
   is a separate world-space input, not expressible in the sketch's local
   frame) and revolves directly, no further transform. `AxisRef.datum`
   resolves to that datum's own origin/xAxis as a documented v1 default (no
   construction-line UX to pick a different one from).
5. [x] **App: interactive sketch tool + finger-only fallback, both wired
   through the real solver/evaluator.** `AppModel`'s `ToolMode`
   (line/rectangle/circle — arc has no interactive tool yet, see below)
   drives a start→drag→end stroke that commits an entity, runs
   `SketchInference` against the sketch-so-far, auto-accepts every match,
   and re-solves (SS5.4's "commit on lift," simplified — no ghosted-glyph
   accept/reject gesture yet, see follow-ups). `MetalView` adds
   `SketchCapableMTKView`, a raw-`UITouch` (`touchesBegan/Moved/Ended/Cancelled`,
   `coalescedTouches`, `preciseLocation(in:)`) overlay separate from the
   existing gesture recognizers — a Pencil touch always wins (SS7.1); a
   single finger touch drives sketching only while it's the sole active
   touch, so a second finger joining hands off to camera gestures instead of
   being misread as part of the stroke. SS7.6's fallback: the 1-finger orbit
   pan recognizer is disabled while a tool is active, a new 2-finger
   `UIRotationGestureRecognizer` takes over orbit, 2-finger pan/pinch are
   unchanged — `Camera.orbit/pan/zoom` themselves are untouched, only which
   gesture drives which flips (`gestureRecognizer(_:shouldReceive:)`
   excludes Pencil touches from every camera-driving recognizer). A sketch's
   world-space touch point comes from a new `MathUtils.unprojectRay` +
   ray/plane intersection against `Datum.localCoordinates(of:)`. An extruded
   sketch becomes a second, independent document root
   (`AppModel.extrudeNodeID`) displayed *instead of* the box+fillet chain
   while present — "Clear Extrusion" switches back; undo/redo already picks
   this up for free since it goes through the same `DocumentHistory` as
   every other edit.
6. [x] **Rendering: sketch strokes reuse the wide-line edge pipeline.**
   `Renderer.update(sketchPolylines:)` feeds solved (and, mid-drag, a
   cheap solve-free preview) sketch geometry through the exact
   `vertex_edge`/`fragment_edge` pipeline B-Rep edges already use — a new
   `Uniforms.isSketch` flag just tints them (blue) and keeps them out of the
   ID-buffer picking space rather than needing a second GPU pipeline.
7. [x] **Compiles and runs.** `swift test` stays green (58/58, headless,
   macOS) — all of #1–4 above plus `DatumTests`' new
   `localCoordinates(of:)`/`worldPoint(from:)` round-trip. Built for the
   iPad Pro 11" (M4) simulator via `xcodebuild`; installed and launched —
   the existing box+fillet demo renders with no regression and the new
   "Sketch" panel is present. No touch-injection tooling was available to
   drive an actual draw-a-rectangle-and-extrude pass through the simulator
   from this environment, so that's still owed as a real on-device/simulator
   interaction check, not just a build+launch smoke test.

**Scoped down from the original description above, explicitly, not silently:**
- **No interactive arc tool.** `SketchEntity.arc`, `SketchSolver`,
  `SketchInference`'s tangent rule, and `SketchProfileBuilder`'s arc-chaining
  (including edge-reversal for a loop traversed opposite an arc's own CCW
  sweep) are all implemented and tested — only the drag-to-draw UI gesture
  for creating one interactively is missing. A 3-point (center/start/end)
  gesture needs on-device feel-tuning to get right, same reasoning as the
  rest of this phase's feel work.
- **No ghosted-glyph accept/reject.** Inference hints auto-commit on stroke
  lift instead of showing a rejectable glyph (shake-to-reject isn't wired
  either). The data model (`InferredConstraint.glyphLocation`) already
  carries what a glyph UI would need.
- **`predictedTouches` unused.** v1 doesn't render a predicted ink trail
  (nothing to hide latency for, since strokes commit on lift rather than
  drawing live), so there was nothing to feed it into yet.
- **No sketch entity picking.** Sketch strokes render but don't participate
  in `Renderer`'s ID-buffer picking — editing an existing constraint/entity
  is Phase 5 "full operations" scope, same as how B-Rep face/edge picking
  isn't wired to a document mutation yet either.

*Automated:* planegcs constraint-solve unit tests (`SketchSolverTests`:
known input → expected solved positions, including an unsatisfiable-
constraints failure case) run headless, alongside `SketchInferenceTests`
(all 4 rules, positive and just-outside-tolerance negative cases),
`SketchProfileBuilder`/extrude/revolve golden-shape tests
(`EvaluatorTests`/`KernelBridgeTests`), and `DatumTests`. *Manual, still
owed:* inference-feel checklist per entity type, on-device with an actual
Pencil — this cannot be judged in a simulator — **plus** a separate
finger-only checklist on an iPhone (or a Pencil-less iPad): does the
tool-mode switch feel discoverable, does two-finger navigation stay usable
mid-sketch, is selection precision tolerable without hover. Also where
Phase 4's manual testing should settle the open "smallest supported
iPhone" question (design doc §15 #7) — try it on the smallest current
iPhone available, not just whatever's at hand.

- [x] *Manual, on an actual device:* accepted by Adam (2026-08-25) — built,
  installed, and launched on his physical iPhone 14 Pro (via `devicectl`,
  same device as Phases 1–3). "Seems to work" — accepted as validated for
  now, same brief-but-real bar Phase 3's confirmation set.

**Still genuinely open, not just unblocking-but-unresolved per Adam's call**
(same pattern as every prior phase's gate — closing isn't the same as every
checklist item being struck off):

- [ ] **Pencil-specific behavior is completely untested.** The iPhone 14
  Pro has no Apple Pencil, so everything actually exercised so far is the
  finger-only fallback path (§7.6) — SS7.1's "Pencil draws, fingers
  navigate" routing, `coalescedTouches`/`preciseLocation` stroke fidelity,
  and hover-before-commit (§7.3) against real sketch geometry have never
  fired. This is the item that matters most, same as Phase 3 flagged for
  hover and it's still true here.
- [ ] No iPad testing at all yet (same gap Phases 1–3 left open) — sketch
  UI layout/density and finger-fallback feel haven't been judged on the
  flagship target.
- [ ] The "smallest supported iPhone" question (§15 #7) is still open.
- [ ] Inference-quality feel (the actual "smart or dumb" judgment SS5.4
  calls out) wasn't specifically part of Adam's brief confirmation — worth
  a dedicated pass per entity type, not assumed from "seems to work."
- [ ] The interactive arc tool, ghosted-glyph reject gesture, and
  `predictedTouches` gaps above are real scope trims, not polish — worth
  scheduling explicitly rather than assuming they'll get picked up
  incidentally.

Gate closed — Phase 5 can start. The items above carry forward as real
follow-ups, ideally picked up once an iPad+Pencil session is in front of
this anyway.

## Phase 5 — Full operations & failure UX (= M5 + §8, in full) — STATUS: implemented

Extrude, revolve, boolean, chamfer wired end-to-end. Failure UX as a
first-class feature per §8.1: keep-last-good-shape on failure, heuristic
diagnosis (radius-vs-edge-length, converging-fillet-count, near-tangent-face
checks), fuzzy-retry ladder on boolean failure (1e-6 → 1e-5 → 1e-4, logged),
one-tap chamfer fallback on fillet failure. Tolerance-inflation tracking and
opportunistic `ShapeFix_Shape` per §8.2. `shell`/`MakeThickSolid` is
explicitly **not** in this phase — §11 flags it as fragile enough to be its
own research spike; it stays in the v2 backlog below.

**Scope expanded beyond the paragraph above, by Adam's explicit direction.**
Investigation at the start of this phase found the kernel/evaluator layer
already supported extrude/revolve/boolean/chamfer/cylinder in full (Phases
2/4), but **no UI anywhere exposed them** — `ContentView` only ever offered a
fixed box+fillet(-all-edges) chain plus one sketch that could extrude and
replace the display. "Wired end-to-end" therefore meant building the real
feature-timeline UI the design doc's core operation set (§1: "sketch →
extrude → revolve → boolean → chamfer → fillet") always assumed, not just the
failure-UX half of this phase's title. Adam also separately flagged that
there was no way to sketch something out roughly and then dial in exact
dimensions afterward — this phase closes that gap too, since it's the same
"typed number, not a drag gesture" principle (§7.5) already governing
box/fillet, just missing for sketches.

1. [x] **Kernel bridge: heuristic diagnosis, fuzzy retry ladder, tolerance
   tracking.** `KernelBridge.mm`/`.h`: `k_fillet_edges`/`k_chamfer_edges`
   append a hedged diagnosis to their existing error message on failure (via
   a new `appendFilletChamferDiagnosis` helper) — "radius may be too large"
   when it's ≥ half the length of an edge sharing a vertex with one being
   filleted (`TopExp::MapShapesAndAncestors` vertex→edge map, edge length via
   a new `GCPnts_AbscissaPoint::Length` call — neither existed in the file
   before), "corner blends... not well supported" when ≥3 of the *requested*
   edges converge at one vertex. `k_boolean` gains a `fuzzyValue` parameter
   (`BRepAlgoAPI_BooleanOperation::SetFuzzyValue`, called via the
   default-constructor + `SetArguments`/`SetTools` split, since the two-shape
   constructors used before this phase call `Build()` internally, too early
   to set fuzzy value) and, on failure, a `BRepExtrema_DistShapeShape`-based
   "faces are nearly touching" hint when the operands are near-but-not-zero
   apart. New `k_max_tolerance`/`k_fix_shape` (SS8.2: `BRep_Tool::Tolerance`
   walk + `ShapeFix_Shape` wrapper). `Shape.boolean` becomes a retry wrapper
   trying the SS8.1 ladder (0 → 1e-6 → 1e-5 → 1e-4) and returning which value
   won; `Shape.maxTolerance`/`Shape.fixed()` expose the new bridge calls.
   **Empirical finding, not guessed:** constructing a real `IsDone() ==
   false` boolean failure (as opposed to a merely messier — but still
   `ok`ay — `UnifySameDomain` result) proved unreproducible with simple
   primitive geometry against this OCCT 8.x build, even at near-tangent
   box/cylinder configurations designed specifically to trigger it (see
   `KernelBridgeTests.testBooleanFuzzyRetryLadderOrderAndDefault`'s comment)
   — OCCT's boolean algorithm turned out to be more robust here than §8.1's
   own framing assumes for simple shapes. The ladder's *mechanism* (order,
   default-value pass-through) is unit-tested; actually watching it engage
   is left to on-device modeling with real, more complex geometry, same
   "feel over correctness" pattern every prior phase's manual checklist has
   already established for things that don't fixture well headlessly.
2. [x] **Evaluator: a soft-diagnostics channel.** `EvaluationResult` gains
   `diagnostics: [NodeID: String]`, distinct from `shapes`' hard
   success/failure — a boolean that only succeeded after loosening its fuzzy
   value, or a shape whose `maxTolerance` crosses a new
   `Evaluator.toleranceWarningThreshold` (0.01mm), is a warning, not a
   failure. `Operation.canInflateTolerance` gates the tolerance check to
   boolean/fillet/chamfer only (a fresh primitive/sketch profile has nothing
   to have inflated); crossing the threshold opportunistically calls
   `Shape.fixed()` before the result is cached.
3. [x] **`FeatureTimeline` (CadKernel, not the App target).** A pure
   `linearize(_ document: Document) -> [FeatureStep]` walks a document
   backward from its one tip via each operation's "primary" input,
   reconstructing the linear build order `AppModel` displays and appends to.
   Lives in `CadKernel` rather than `App/` despite being an app-facing
   concept — it's pure `Document`/`Operation` logic with no UIKit/SwiftUI
   dependency, and there's no App-level XCTest target to put it in instead
   (there still isn't one; ROADMAP's own testing strategy already prefers
   headless coverage for pure logic over a device-dependent target).
4. [x] **`AppModel` rewritten around the feature timeline.** Replaces the
   fixed `boxID`/`filletID`/`extrudeNodeID` fields with `features:
   [FeatureStep]` (the linear, displayed chain — always exactly one root,
   same rendering assumption every phase before this one has made) and
   `stagedBody: FeatureStep?` (one freestanding primitive or sketch
   extrude/revolve awaiting a boolean combine — generalizes Phase 4's single
   `extrudeNodeID` overlay to any primitive/sketch kind, explicitly **not**
   nested: a staged body is never itself further filleted before being
   merged in). `Document`/`DocumentHistory` stay the sole source of truth;
   `features` is rebuilt from `history.current` via `FeatureTimeline
   .linearize` after every commit/undo/redo, never stored independently.
   Autosave now persists/restores the whole `Document` (every feature, every
   sketch) rather than Phase 1-4's two scalar params.
   **Deliberate scope trims, explicit not silent:**
   - Only the *last* feature is deletable (keeps this a stack, not general
     tree editing).
   - Only sketch-based (extrude/revolve) features are re-editable
     (`editSketchFeature`); a box/cylinder primitive is immutable once
     created in this pass — correcting one means deleting-and-re-adding as
     long as nothing downstream depends on it yet.
   - A staged body can be *previewed* (`togglePreviewStagedBody`, a
     display-only swap that never touches undo history/autosave) but never
     rendered simultaneously alongside the tip — same reasoning Phase 4's
     own notes already gave for not combining multiple shapes' meshes for
     display: real, but needs face/edge-ID-space offsetting that's more
     machinery than this pass's actual point.
   - Chamfer's optional distance+angle variant has no UI (always symmetric
     distance) — matches the existing bridge comment that v1 has no UI for
     picking which of an edge's two adjacent faces the angle is measured
     from.
5. [x] **Edge picking → fillet/chamfer selection, no renderer changes.**
   `EdgeSelectionMode.tapToSelect` + `AppModel.handlePick` looks up a tapped
   edge's already-computed polyline in `edges` (Phase 3's
   `k_edge_polylines`, already held for rendering) and takes its midpoint as
   the 3D point behind `JunctionRef.selection(_:filter: .nearPoint(...))` --
   exactly the mechanism `JunctionRef.nearPoint`'s own doc comment describes
   ("we record the 3D point they tapped... on re-evaluation we find the
   nearest edge"). Face picks stay a label only, as Phase 3 already scoped —
   neither fillet/chamfer nor boolean need one.
6. [x] **Sketch dimensioning + re-edit (the "resize things" gap).** A tap
   that barely moves (`sketchTouchEnded`'s new `tapVsDragThreshold` check,
   repurposing what was previously a silently-discarded degenerate stroke)
   selects the nearest committed line/circle/arc instead of drawing a new
   one; a typed "Dimension" field then adds or updates (never accumulates —
   tracked via a `dimensionConstraints: [SketchEntityID: SketchConstraintID]`
   map) a `.distance` or `.radius` driving constraint and re-solves. A
   rectangle's edges are ordinary lines (SS5.1: "four constrained lines"),
   so this covers width/height with no rectangle-specific UI at all.
   `editSketchFeature` re-opens an already-committed extrude/revolve
   feature's sketch for further editing, updating the same `SketchID`/
   `NodeID` in place on re-commit so downstream features re-evaluate against
   the edited profile off the same memoized `Evaluator` cache as any other
   edit. Both use only already-implemented, already-tested solver plumbing
   (`SketchSolver`'s `.distance`/`.radius` cases, wired to planegcs since
   Phase 4) — no `CSketchBridge` changes needed.
7. [x] **`ContentView` rebuilt around the timeline.** Features list (each
   step's label, inline per-node error/diagnostic from the new
   `evaluationErrors`/`evaluationDiagnostics`, a "Try chamfer instead" button
   when a `.fillet` step failed, delete-last), Add Body (box/cylinder fields
   + New Sketch with an Extrude/Revolve picker), a Staged Body section
   (preview toggle + Union/Subtract/Intersect + Combine/Discard) shown only
   when one exists, and a Fillet/Chamfer section (Fillet/Chamfer picker,
   value field, All-edges/Tap-to-select picker).
8. [x] **Compiles, builds, and renders.** `swift test` in `Packages/CadKernel`
   — 70/70 passing headlessly on macOS (12 new: fuzzy-ladder order/default,
   oversized-radius and corner-blend heuristic messages, tolerance/fix
   round-trip, 5 `FeatureTimeline.linearize` fixtures, boolean
   subtract/intersect golden-shape cases, one end-to-end `.boolean`
   Evaluator test). Regenerated the Xcode project via `xcodegen generate`
   and built the App target for the iPad Pro 11" (M4) simulator via
   `xcodebuild` after fixing a `Foundation`/`CadKernel` `Operation` type-name
   collision (qualified as `CadKernel.Operation` at the ambiguous call
   sites) and an initializer-ordering bug in the new `AppModel.init()` (read
   `self.features` while `history`, a later stored property, was still
   unassigned — fixed by building every seed value as a local `let` first,
   the same pattern every prior phase's own `init()` already used, per its
   own comment). Installed and launched on that simulator: the default
   40×30×20mm/r3 box renders correctly, with the new Features/Add Body/
   Fillet-Chamfer sidebar sections all present (screenshot taken during this
   build).

**Still genuinely open, not just unblocking-but-unresolved** (same pattern as
every prior phase's gate):

- [ ] **No interactive on-device/simulator pass at all.** Like Phase 4's own
  note, no touch-injection tooling was available in this environment to
  drive an actual Add-Cylinder → stage → combine, edge-tap → fillet, or
  sketch-draw → dimension → resize pass through the simulator — only a
  build+launch+screenshot smoke test happened here. This is the manual
  checklist item that actually matters most for this phase, since it's
  exactly the new interactive surface Adam asked for.
- [ ] The heuristic diagnosis messages (oversized radius, corner blend,
  near-tangent boolean) are unit-tested for *triggering*, but "is the message
  accurate on a real part" per this phase's own manual-testing note is still
  unconfirmed by a human.
- [ ] A genuine fuzzy-retry-ladder-needing boolean failure was never actually
  observed (see item 1's empirical finding above) — worth a specific,
  deliberate on-device attempt with real (not toy-primitive) geometry before
  concluding the ladder is dead code.
- [ ] The three scope trims under item 4 (delete-last-only, sketch-only
  re-edit, no simultaneous staged-body display) are real trims worth
  revisiting once Phase 7's L-bracket test surfaces whether they're actually
  limiting, not assumed to be fine.

*Automated:* one golden-shape regression test per operation type; a fuzzy-retry
ladder test that asserts escalation order and that the success tolerance gets
surfaced to the caller. *Manual:* deliberately trigger each heuristic
diagnosis on a real part (radius too large, 3-way corner blend, near-tangent
boolean) and confirm the message is accurate, not just present.

## Phase 6 — Export, Files, polish (= M6, in full)

STEP AP214 fallback writer, `UIDocumentBrowserViewController` + UTI
registration replacing the Phase 1 share-sheet-only flow, acknowledgements
screen with full OCCT/planegcs/Eigen license texts (§13 — this is a
compliance requirement, not a nice-to-have), Pencil Pro affordances (squeeze
→ contextual palette, barrel roll → plane rotation/dimension scrub, haptics
on snap, double-tap → last two tools). Pencil Pro items are additive polish
on Pencil-capable iPads only — nothing here blocks or changes the iPhone/
Pencil-less-iPad fallback from Phase 4.

## Phase 7 — v1 acceptance: the L-bracket test (= M7)

Model the §1 success criterion for real: filleted L-bracket, two counterbored
holes, under five minutes, Pencil-only, STEP opens clean in Fusion 360 with
selectable faces and measurable bores. This is the actual v1 ship gate, not
Phase 1's rehearsal of it. If it takes longer or the STEP is dirty, iterate
before adding anything from the backlog below.

**Companion check, not part of the gate:** the same document/kernel/export
stack producing a correct result on a simpler part via the finger-only
fallback on an iPhone. Per design doc §1, iPad + Pencil stays the formal v1
success criterion — this is a lighter parity check confirming the shared
codebase actually holds up on the secondary target, not a second bar v1 has
to clear.

---

## Backlog (post-v1, not scheduled)

Everything the design doc's Non-Goals (§1) and §11/§12 explicitly push out:

- Shell/`MakeThickSolid` research spike (§11 — high fragility, treat as a
  spike with an explicit kill criterion, not a committed feature).
- STEP import (§9 — read path is straightforward; the "imported body you
  can't edit parametrically" UX story is not).
- 3MF export (§9).
- IGES export (§9 — low priority, legacy).
- Second backend research: Fidget (Rust, Apache-2.0, active successor to the
  now-dormant libfive) as an SDF backend for unfailing live-preview fillets,
  per §12. Explicitly not v1; revisit only after Phase 7 ships.
- Sketch-on-face (§15 open question #5 — reintroduces the topological-naming
  problem the whole document model was designed to avoid; datum-planes-only
  is the safe default until there's a specific reason to revisit).
- Assemblies, mates, multi-part documents, full parametric history with
  topological naming, drawings/dimensioning/GD&T/BOM, sweeps/lofts/complex
  surfacing, and any collaboration/sync — all explicit v1 Non-Goals (§1),
  restated here so they don't creep back in through a feature request.

---

## Testing strategy (applies across all phases)

- **Pure-Swift logic (document model, evaluator, undo, JSON serialization):**
  full XCTest coverage. No device needed, fast, run on every change.
- **Kernel bridge / OCCT operations:** headless golden-shape tests
  (volume, bounding box, face/edge count, `BRepCheck_Analyzer` pass) built
  against the macOS/Catalyst slice of the xcframework — no iPad required, so
  these can run locally on every change even before there's a CI runner.
- **planegcs constraint solving:** headless input→solved-position tests,
  same rationale.
- **Rendering, picking, hover, Pencil gestures, finger-only-fallback
  gestures, inference feel, haptics:** cannot be automated meaningfully.
  Each phase above ends with a manual on-device checklist instead of a test
  suite; these checklists should live as PR/changelog entries (what was
  tested, on which device, pass/fail), not be treated as satisfied by the
  automated suite passing. From Phase 4 on, "on which device" should cover
  both a Pencil-capable iPad and an iPhone/Pencil-less iPad — they exercise
  different code paths (§7.1 vs §7.6).
- **No CI is configured yet** — there's no remote to hang it off. Once one
  exists, the macOS/Catalyst-headless tests (document model, kernel bridge,
  planegcs) are the ones worth putting in CI; the manual checklists stay
  manual regardless.

## Open decisions (need your call before/soon after Phase 1 starts)

1. ~~**Document file extension/UTI**~~ — decided: `.icad`. §3.5 left this
   `.???`/TBD; full UTI registration (Info.plist exported type, icon,
   `conforms-to public.json`, `UIDocumentBrowserViewController` document
   types) is still Phase 6 work, but the extension string itself is fixed now
   since Phase 1's document JSON round-trip tests reference it. Renameable
   later if needed — no fixtures depend on it yet.
2. ~~**App license**~~ — decided: Apache-2.0. `LICENSE` added at repo root.
   §13 marked this TBD (MPL-2.0 or Apache-2.0 suggested); went with
   Apache-2.0 over LGPL for the app's own code since LGPL's relink /
   reverse-engineering obligations are meant for libraries and add nothing
   here — planegcs's plain-LGPL obligation is already satisfied by
   publishing full app source regardless of what license that source carries.
3. ~~**OCCT version pin**~~ — confirmed by Adam (2026-08-23): `V8_0_1`,
   locked in. This is a real commitment, not just a default anymore —
   moving off it later means re-validating every toolkit-name/API deviation
   already logged in CHANGELOG.md (the OCCT 8.x Data Exchange toolkit
   renames, the `BRepPrimAPI_MakeBox` `Build()` timing) against whatever
   version replaces it, so treat a future version bump as a deliberate,
   scoped decision, not a routine dependency update.

All three open decisions from Phase 0 are now resolved. Future decisions
needing your input will show up here as they arise, not because the list
was pre-seeded with the eventual full set.
