# Roadmap

Source design: [`cad-app-design.md`](./cad-app-design.md). This file sequences
that design into shippable phases. It supersedes the ordering in the design
doc's §14 Milestones (M0–M7) but not the content — every M-number is folded
into a phase below, just resequenced.

## Where things stand (2026-10-25)

- **Built:** Phases 0-5 and 5b-6l (kernel, document model, renderer,
  sketching, operations, failure UX), the UI redesign U1-U7, the rest of the
  UI design doc U8-U11, and U12's follow-ups (Replace Face, snapping for
  every glyph and a draggable pivot, Extend and live projection, box select
  adding and picking faces, real section caps and Section only, pattern and
  mirror references that follow what they were picked from, nested folders
  for sketches and planes, remappable hotkeys).
- **Tested:** 378 headless kernel tests (`swift test`), 81 in-process app
  tests and 19 simulator UI tests (iPhone 17 Pro), all passing -- three
  tiers, see `TESTING.md` (2026-11-30).
- **Not yet confirmed on a device -- any of U1-U12.** Phase D below is the
  pass that closes that gap; two U12 items (whatever Phase D finds, Esc /
  Cmd-K) wait on it.
- **Next after that:** Phase 6 (files, export, licences, Pencil Pro), then
  the Phase 7 L-bracket acceptance test.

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

**UI source design (added 2026-10-24):**
[`~/work/research/cad-ui-design-doc.md`](../research/cad-ui-design-doc.md)
(the touch-first CAD UI design doc) governs how the UI looks and behaves from
Phase U1 on. Where it and `cad-app-design.md` disagree on UI, the UI doc
wins; where it's marked ⚠, prototype before treating it as spec. The two
deliberate deviations are listed under "UI redesign" below.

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

## Phase 5b — Independent workflow rework — STATUS: implemented, pending on-device validation

Reopens two decisions Phase 5 shipped, based on Adam's direct workflow
feedback after using the app: sketching had no visible orientation cue, and
sketch/extrude/fillet weren't actually independent tools. In his words:
there wasn't a way to see what axis something was drawn on; drawing a shape
and being forced into an extrude decision right away didn't make sense; there
was no discoverable way to set or edit an exact dimension on a drawn
line/entity; each tool should be independent rather than defaulting into the
next one automatically. A lettered sub-phase rather than a renumbered Phase 6
— avoids renumbering the design doc's M6/M7 section titles and
`ShareSheet.swift`'s existing "Phase 6" comment.

All four fixes are App-target-only (`AppModel`, `ContentView`, the Metal
renderer) — no `CadKernel` changes. `Document.sketches` was already a side
table independent of the feature DAG, and `FeatureTimeline.linearize` never
touches it, so "a finished sketch not yet consumed by any feature" already
survived undo/redo/autosave with zero kernel plumbing; this was purely a
matter of no longer forcing the extrude/revolve decision inside the old
`commitSketchOperation`.

1. [x] **No more default box+fillet seed.** `AppModel.defaultFeatures()` (a
   hardcoded Box 40×30×20 + Fillet r=3 seeded into every brand-new document)
   is gone; a fresh document now starts genuinely empty. Also fixed a second,
   previously-hidden instance of the same bug: the autosave-restore path used
   to silently re-seed the same demo box+fillet any time the feature list
   legitimately emptied out (delete-your-last-feature, relaunch), since an
   intentionally-empty document was indistinguishable from "never had one."
2. [x] **Finishing a sketch no longer forces an extrude/revolve decision.**
   `commitSketchOperation()` is replaced by `finishSketch()`, which just
   saves the profile into `Document.sketches` — the Extrude/Revolve picker
   and distance/angle field, previously shown unconditionally the whole time
   a sketch was active, now only appear when re-editing an already-committed
   feature (`editSketchFeature`, which already made that choice and should
   keep it). A new `AppModel.finishedSketches` (backed by a small ordered
   `unconsumedSketchOrder`, mirroring the existing `findOrphanNode` "leftover
   node" pattern but for sketches) surfaces every finished-but-unattached
   profile in a new, always-visible "Profiles" `ContentView` section, each
   with its own independent Extrude/Revolve/Edit/Delete actions
   (`extrudeProfile`/`revolveProfile`/`editProfile`/`deleteProfile`) —
   sketching, extruding, and filleting are now three genuinely separate,
   user-invoked steps instead of one fused action.
3. [x] **Visible sketch-plane grid + axes.** The renderer previously drew
   nothing for the active sketch plane besides the user's own strokes — no
   way to see orientation while drawing. `Renderer.update(sketchDatum:)`
   generates a fixed ±200mm/10mm-spacing grid plus a red X-axis and green
   Y-axis line straight from the sketch's own `Datum.origin/xAxis/yAxis` (no
   kernel change needed), reusing the existing wide-line edge pipeline —
   `Uniforms.isSketch: UInt32` widened to `Uniforms.lineKind` (0 = B-Rep
   edge, 1 = sketch stroke, 2 = grid/axis, colored in `fragment_edge` by
   repurposing `EdgeVertex.edgeId` as a kind tag rather than a per-entity
   index). Grid/axes are tied directly to `sketchDatum != nil`, so they only
   ever show while a sketch is actually active.
4. [x] **Discoverable dimension labels.** Dimension editing already existed
   mechanically (`selectNearestEntity`/`commitDimension`, from Phase 5's own
   "resize things" fix) but was invisible — no on-screen indication of an
   entity's current value, and selecting one required an exact, unmarked
   tap-not-drag within 3mm. Every sketched line/circle/arc's current
   length/radius is now always shown as an on-screen label (`AppModel`
   computes `sketchDimensionLabels` from the same solved-sketch data
   `updateSketchRenderGeometry` already builds polylines from;
   `Renderer.project(_:viewSize:)` — already present since Phase 4/5 but
   never actually called until now — re-projects them to screen space every
   frame, alongside the existing `onDistanceChanged` hook, so a SwiftUI
   `.overlay` on `MetalView` can render them as tappable capsules that track
   the camera for free). Tapping a label calls the new
   `AppModel.selectSketchEntity(_:)`, sharing the same dimension-seeding
   logic `selectNearestEntity`'s geometric tap-to-select already had (now a
   fallback, not the only path).
5. [x] **Compiles and builds.** `swift test` in `Packages/CadKernel` — same
   70/70 passing headlessly (nothing here touches `CadKernel`). Regenerated
   the Xcode project via `xcodegen generate` and built the App target for
   the iPad Pro 11" (M4) simulator via `xcodebuild` — clean build, no new
   warnings in any touched file. Installed and launched on that simulator: a
   fresh document's sidebar shows an empty "Features" list and an empty
   "Profiles" section (`"Finish a sketch to see it here."`), confirming the
   default-fillet removal end-to-end (screenshot taken during this build).

**Still genuinely open, not just unblocking-but-unresolved:**

- [ ] **No interactive on-device/simulator pass at all**, same caveat every
  prior phase has carried — no touch-injection tooling is available in this
  environment, so the actual draw-a-rectangle → see the grid/axes →
  Finish Sketch → see it in Profiles → Extrude independently → apply a
  fillet only when explicitly asked, and draw-a-line → see its length label
  → tap it → retype the dimension → watch it resize flows were never
  interactively exercised here — only build+launch+screenshot. This is the
  item that actually matters most for this phase, since it's exactly the
  workflow gap Adam asked to fix.
- [ ] Whether the SwiftUI `.overlay`-on-`MetalView` label buttons actually
  hit-test cleanly against the MTKView's own gesture recognizers (orbit pan,
  tap, hover) underneath them is unverified — flagged as a real risk in
  planning, not assumed to just work. If tap targets prove unreliable on
  device, the documented fallback is a `UIHostingController`-backed UIKit
  overlay instead of the SwiftUI one.
- [ ] The grid is a fixed ±200mm/10mm extent regardless of zoom, and only
  ever shows while a sketch is active (no always-on world-origin grid
  outside sketch mode) — both deliberate scope trims for this pass, not
  fixed.
- [ ] `entitySelectionRadius`/`tapVsDragThreshold` (Phase 5) are still
  mm-based, not screen-pixel-based, so the geometric tap-to-select fallback's
  effective tolerance still shrinks/grows with zoom. The label overlay is
  now the primary way to select an entity, so this matters less than it did,
  but it's still a real papercut, not fixed by this pass.

*Automated:* none new — everything in this pass is either UIKit/SwiftUI/Metal
glue or thin `AppModel` logic over already-tested `CadKernel` primitives,
with no App-level XCTest target to put new tests in (same established
project convention). *Manual:* the full sketch → grid/axes → Finish Sketch →
Profiles → Extrude/Revolve → Fillet/Chamfer flow, and the draw → dimension
label → tap → retype → resize flow, both need a real interactive pass on
Adam's device.

## Phase 5c — Sketch interaction redesign — STATUS: implemented, pending on-device validation

Adam installed Phase 5b on his iPhone 14 Pro and tested it directly, then
reported four real problems with the actual interaction feel: no way to
deselect a tool (so no way to orbit while sketching — only a hidden
two-finger-twist gesture worked, undiscovered); a tool stays armed after
drawing a shape, inviting an accidental second one; dimensions render as a
bare floating number instead of a real CAD-style dimension line
(`<------12.0------>`); and Extrude/Revolve lived in a permanently-visible
sidebar section even while still mid-sketch, when he explicitly didn't want
extrude competing for attention while still setting up dimensions — instead
wanting to select the drawn area and only then see extrude options. This
phase reopens those four Phase 5b decisions. All four fixes are App-target-
only, same as 5b — no `CadKernel` changes; investigated first and confirmed
`SketchProfileBuilder` only ever supports one simple closed loop per sketch
(no holes, no multiple regions), so "select the area" never needs region
disambiguation — there's at most one, ever.

1. [x] **Tool deselect.** `ToolMode.none` already meant "select/orbit," but
   nothing reachable ever set it once a sketch started. `AppModel.selectTool(_:)`
   now toggles (`toolMode = (toolMode == mode) ? .none : mode`); a new
   "Select" button joins Line/Rect/Circle in `ContentView`'s tool row;
   `beginSketch()`/`editSketchFeature`/`editProfile` all default to `.none`
   instead of `.line` on entry, landing in Select (grid/axes visible, free
   orbit) rather than immediately arming a draw tool. No `MetalView` change
   needed — its `orbitRecognizer?.isEnabled = !toolActive` wiring already
   does the right thing the moment `toolMode` is genuinely `.none`.
2. [x] **One-shot tools.** `commitEntity` now reports whether it actually
   added an entity (a degenerate near-zero-length drag still no-ops);
   `sketchTouchEnded` sets `toolMode = .none` after a real commit, so
   drawing a second shape requires re-tapping the tool button.
3. [x] **Real CAD-style dimension lines.** New `AppModel.dimensionLines(sketch:solved:datum:)`
   (published as `sketchDimensionLines`) generates extension lines from each
   line entity's endpoints out to a fixed perpendicular standoff (6mm), an
   offset dimension line between them, and outward-facing arrowhead chevrons
   at both ends (`<------12.0------>`, matching what was asked for) — plus,
   for a circle/arc, an actual radial line from center to the labeled edge
   point with one arrowhead (there wasn't a line there before, only the
   floating label). The dimension label itself moves to sit on the offset
   dimension line rather than overlapping the stroke. Rendered via a fourth
   `Uniforms.lineKind = 3` through the same wide-line pipeline the grid/axes
   (`lineKind = 2`) already use — a new `Renderer.update(sketchDimensionLines:)`
   + buffer + draw pass, and a `lineKind == 3` color branch (warm amber) in
   `fragment_edge`. One fixed perpendicular offset direction, not
   polygon-interior-aware — on a concave profile a dimension line can
   occasionally cross the shape's interior; a known limitation, not solved
   here.
4. [x] **Tap the area, then see Extrude/Revolve.** New `AppModel.sketchProfileOutline`
   (world-space, flattened from `SketchProfileBuilder.buildProfile`'s
   `[ProfileSegment]` whenever the sketch currently forms one valid closed
   loop — correctly respecting `ProfileSegment.arc`'s `reversed` flag when
   flattening, which does not renegotiate start/end angle, only traversal
   order, so a naive flatten would bowtie any profile with a chained arc)
   is re-projected to screen space every frame exactly like the existing
   dimension labels (`Renderer.onProfileOutlineProjected`, no new GPU
   pipeline). `ContentView` draws a non-interactive translucent fill
   (`.allowsHitTesting(false)` — a large gesture-recognized region risked
   eating one-finger orbit drags starting inside it, so this was designed,
   then deliberately rejected during planning) plus a small capsule pill —
   the same proven tap-target pattern the dimension labels already use —
   near the outline's centroid, shown only once drawing has stopped
   (`toolMode == .none`) and only for a fresh/reopened profile
   (`!isEditingExistingSketch`; a re-edit of an already-committed feature
   keeps the existing sidebar "Update" path). Tapping it opens a floating
   Extrude/Revolve card calling new `extrudeActiveSketch()`/
   `revolveActiveSketch()`, which collapse the old `finishSketch()` +
   by-ID-extrude two-step into one action. The sidebar "Profiles" section
   stays as the secondary/fallback path for a profile finished earlier and
   revisited later, trimmed down to entity-count + Edit + Delete — its
   Extrude/Revolve buttons and typed fields are gone, since Edit reopens the
   profile as the active sketch (landing in Select per fix 1), immediately
   showing the same contextual popup again if it's still valid. The old
   by-ID `extrudeProfile`/`revolveProfile` methods were deleted as dead code
   once nothing called them any more, rather than left stranded.
5. [x] **Compiles and builds.** `swift test` in `Packages/CadKernel` — same
   70/70 passing (nothing here touches `CadKernel`). Regenerated the Xcode
   project and built the App target clean (no new warnings in any touched
   file) for both the iPad Pro 11" (M4) simulator and, once his phone was
   reachable again mid-session, directly on Adam's iPhone 14 Pro via
   `xcrun devicectl`, so he could re-test the actual interaction feel
   immediately rather than waiting on a simulator screenshot proxy.

**Still genuinely open:**

- [ ] This entire phase is about tap/gesture feel more than any prior one —
  automated/screenshot verification here only confirms "builds and
  renders," not "feels right." The tap-vs-orbit-drag conflict (even the
  small-pill version — same risk category Phase 5b's labels already
  carried, just not yet confirmed safe), dimension-line standoff
  readability at various zoom levels, and whether one-shot tools feel right
  or just annoying once actually used for a real part are all questions
  only Adam's on-device pass can answer.
- [ ] Dimension-line offset uses one fixed perpendicular direction (item 3)
  — not polygon-interior-aware, so a concave profile can render a dimension
  line across its own interior. Not solved this pass.
- [ ] The grid/axes scope trims from Phase 5b (fixed extent, sketch-only
  visibility) and the mm-based (not screen-px-based) tap tolerances from
  Phase 5 are both still open, unchanged by this phase.

## Phase 5d — On-device fixes from Adam's first real test pass — STATUS: two fixes implemented, rest under discussion

Adam installed Phase 5c on his iPhone and actually drew with it. Two real
bugs came back immediately; the rest of his feedback surfaces open design
questions bigger than a same-pass fix — see "Still genuinely open" below for
those, not silently deferred.

1. [x] **Dimension lines rendered visibly wrong on a rectangle.**
   Phase 5c's perpendicular-offset design (extension lines out to a
   standoff, matching standard drafting style) has a real bug on any closed
   loop of consistently-wound connected lines: a single fixed
   left-hand-normal direction per segment offsets *every* side toward the
   same side consistently, which for a closed rectangle means toward the
   interior on some sides and away on others — visibly crossing the shape,
   exactly what Adam saw ("dimensions appear offset from the actual rect").
   Fixed per his own direction after seeing it on-device: dimension
   arrowheads now sit **inline** with the entity itself (`<---12.0--->`
   coincident with the line, no perpendicular offset at all) — this is what
   the original single-line case already looked like before any offset was
   added, and it's now applied uniformly. `lineDimensionOffset`/the
   standoff constant are deleted; `dimensionLines`/`dimensionLabels`
   (`AppModel.swift`) simplified accordingly. Circle/arc radial dimensions
   were already inline by construction and are unchanged.
2. [x] **Stuck keyboard.** Tapping back into the 3D view (to orbit, pick, or
   draw) after typing into a numeric field didn't dismiss its keyboard at
   all — `MetalView` is a raw `UIViewRepresentable` capturing its own
   touches, so SwiftUI's usual "tap outside a text field" dismissal never
   got a chance to fire. Fixed with an explicit `resignFirstResponder`
   dispatch (`hideKeyboard()`, `ContentView.swift`) called from `onPick`/
   `onSketchTouchBegan`, which together cover every touch-down into the 3D
   view.

3. [x] **Don't show a redundant dimension on a rectangle's equal opposite
   side.** Editing one side moving the other is inherent to how a
   rectangle is built (`SketchConstructionHelpers.rectangle`: shared
   corners + horizontal/vertical constraints topologically force opposite
   sides equal — no separate "equal length" constraint is doing it) — not a
   bug, and Adam's call once he understood that was to keep editing-one-
   moves-both as-is, but stop showing a dimension on both. New
   `AppModel.suppressedParallelDuplicateLines` groups line entities by
   (solved length, sign-canonicalized direction) — no `CadKernel`/
   constraint-model change, purely a display-layer dedup — and within any
   group of 2+, hides all but one from `dimensionLabels`/`dimensionLines`.
   The hidden side stays editable indirectly through the one still shown.

**Still genuinely open — real design questions, not yet resolved:**

- [ ] **Draggable line endpoints with snap/unsnap.** Grab an endpoint and
  move it; snap (coincident constraint) when dragged near another
  endpoint; pull away to unsnap. Real, substantial new sketch interaction
  (endpoint hit-testing distinct from entity hit-testing, live constraint
  solving while dragging, snap-radius + constraint add/remove on
  snap/unsnap) — comparable in scope to the original Phase 4 sketch-drawing
  work itself. Adam asked for this to get its own planning pass rather than
  being built speculatively alongside everything else here — see Phase 5e.
- [ ] Dragging a dimension's own position (both "move the dimension line"
  and "slide it along the entity") was asked for against the *old*
  perpendicular-offset design; with dimensions now inline (fix 1), there's
  no offset position left to drag — revisit only if inline dimensions
  themselves turn out to need repositioning for readability once tested.
- [ ] The "select two sides, specify the distance between them" idea from
  Adam's original message is still unresolved as a concept — not attempted,
  since the dedup above (fix 3) addresses the actual annoyance (redundant
  display) without needing a new distance-between-two-parallel-lines
  constraint type that doesn't exist in the model yet. Revisit only if the
  dedup heuristic itself proves insufficient on a real part.

## Phase 5e — Draggable sketch points with snap/unsnap — STATUS: implemented, pending on-device validation

Adam's own ask, given its own planning pass per his request: "if I put a
line down, i should be able to grab the ends and move them around, if I
move close to another end of a line, we should snap to connect, if I pull
after the snap then we can unsnap the ends so I can move it elsewhere."

Turned out not to need any `CadKernel` change at all —
`SketchConstraint.coincident` already exists and is already how
`SketchInference` snaps a brand-new stroke's endpoint to an existing point
on commit; reusing that exact idiom for drag-to-snap/pull-to-unsnap means
snap = add a `.coincident` constraint between two point IDs, unsnap =
remove it. No point-ID merging, no ambiguity about which entity was meant —
a rectangle corner's single *shared* point ID (structural, not a
constraint) has nothing to unsnap and just moves as one joint, same as
dimension-editing already does.

1. [x] **Grab, drag, snap, unsnap.** `AppModel.sketchTouchBegan` grows a
   `grabbedPoint: SketchPointID?` parameter — non-nil only when
   `MetalView.Coordinator`'s hit-test (`grabbablePoint(at:in:)`) found an
   existing point under a Select-mode touch. While dragging: a cheap,
   solve-free preview (mutating a copy of the last `solvedSketch`, fed
   through the existing `committedPolylines`) — no `SketchSolver.solve`
   call per frame, matching how drawing a brand-new entity already previews
   before its real solve. Past a small movement threshold
   (`unsnapDragThreshold`), any existing `.coincident` constraint on the
   grabbed point is removed once (the unsnap). On release: the real
   position is written in, a new `.coincident` constraint is added if
   another point is within `SketchInference.defaultSnapRadius`, then one
   real `resolveActiveSketch()` — this is where a snap actually pulls into
   place and where a dragged rectangle corner's own constraints reconcile
   the drag into whatever's still valid. A live cyan highlight ring
   (`sketchSnapHighlight`, new `Uniforms.lineKind = 4`) shows the current
   snap candidate while dragging.
2. [x] **The touch-routing change this needed.** This is the first change
   in the whole Phase 5b–5e arc to touch actual gesture-recognizer-vs-raw-
   touch arbitration, not just add new overlay/rendering on top of it.
   Previously, one-finger orbit was simply *disabled* whenever a draw tool
   was armed (`orbitRecognizer.isEnabled = !toolActive`) — a blanket
   per-mode toggle, not per-touch. Select-mode point-dragging needs a single
   one-finger touch-down to mean two different things depending on *where*
   it landed, so `Coordinator.gestureRecognizer(_:shouldReceive:)` (already
   existed, previously only excluding Pencil touches) now also rejects the
   touch for `orbitRecognizer` specifically when it's within grab radius of
   an existing point — orbit never starts recognizing for that touch at
   all, and `SketchCapableMTKView.touchesBegan`'s capture gate widens
   (using the same hit-test) to claim it for the raw-touch stream instead.
   Everywhere else in Select mode, both are completely unchanged.
3. [x] **Compiles and builds.** `swift test` in `Packages/CadKernel` — same
   70/70 passing (nothing here touches `CadKernel`, confirmed deliberately
   during planning). Regenerated the Xcode project and built the App target
   clean for both the simulator and Adam's iPhone 14 Pro (`xcrun devicectl`)
   — no new warnings in any touched file.

**Still genuinely open:**

- [ ] This is entirely gesture/touch-routing behavior, more so than any
  prior phase in this arc — a clean build confirms nothing regressed at
  compile time, but whether orbit still feels right everywhere *except*
  directly on a point, and whether grabbing/dragging/snapping itself feels
  right, are both real questions only Adam's on-device pass can answer.
- [ ] Only literal `Sketch.points` entries are draggable (line endpoints,
  circle/arc centers) — an arc's start/end are derived, not stored
  (`SketchEntity.arc`'s own doc comment), so they aren't independently
  draggable this pass.
- [ ] No live re-solve during the drag (by design, for performance —
  `SketchSolver.solve` rebuilds its `GCS::System` from scratch every call)
  means a dragged rectangle corner won't visibly "fight" its own
  constraints until release, where it snaps into whatever's actually valid.
  Whether that feels right versus a live constrained-drag is untested.

## Phase 5f — Remove the extrude-area fill — STATUS: implemented, pending on-device confirmation

Adam, testing Phase 5e on the iPad simulator, reported "there's this blue
box behind the rectangle with dimensions rather than something like
`|<-----dimension---->|`." Screenshotted the actual simulator state (a
rectangle left over from earlier testing) and confirmed by sight: the
translucent profile-outline fill from Phase 5c/5d (`Color.accentColor
.opacity(0.18)`, drawn to visually hint "this area is extrudable") was
sitting directly on top of the Phase 5d inline dimension arrows, muddying
them, and its edges didn't even align cleanly with the actual rectangle
sketch strokes — worth investigating further on its own, but moot once
removed. It was always decorative only (per Phase 5c's own planning
review, the small pill button was the actual tap target even when the fill
was still there), so the fix is a straight deletion: the
`Path { ... }.fill(...)` block in `ContentView.swift`'s tap-to-extrude
overlay is gone; only the pill remains as the extrude/revolve trigger.

Couldn't re-screenshot the exact same rectangle afterward to visually
confirm — the in-memory active-sketch state that produced it isn't
persisted across a relaunch (by design; only finished/committed sketches
survive in `Document`), and there's no touch-injection tooling in this
environment to redraw one. Confirmed instead via a clean rebuild (no
warnings) and direct code inspection that the fill can no longer render at
all. Needs Adam's own on-device look to close out.

## Phase 5g — Draggable dimension offset — STATUS: implemented, pending on-device confirmation

Adam drew a rectangle and found `<---32.2--->` locked exactly onto the line
it measures, with no way to move it above/away from the geometry for
readability. Asked for drag-to-reposition specifically (over a simpler
tap-to-cycle-preset alternative offered during planning), understanding it
extends the same touch-routing layer Phase 5e's point-dragging just built.

1. [x] **Grab a dimension, drag it off its line, release.** New
   `AppModel.dimensionOffsets: [SketchEntityID: Double]` (signed
   perpendicular offset, mm; absent/0 = today's inline default,
   unchanged code path — zero regression risk on the common case).
   `SketchGrabTarget` (new small enum: `.point`/`.dimension`) replaces the
   Phase 5e closure's bare `SketchPointID?`, so a Select-mode touch-down now
   resolves to one of three things: nothing, a point to drag (Phase 5e,
   byte-for-byte unchanged), or a dimension to reposition (new). Repositioning
   needs no solver call at all (dimension position is pure display, doesn't
   affect geometry) — `sketchTouchMoved` just projects the touch onto the
   line's perpendicular and writes the offset directly, live, every frame.
   `dimensionLines`/`dimensionLabels` resurrect the extension-line/offset
   shape Phase 5c originally had and Phase 5d deleted — safe to bring back
   now because the offset is always user-chosen, never auto-computed, so
   Phase 5d's actual bug (one fixed direction being wrong on some sides of
   a closed loop) can't recur.
2. [x] **Grab-target hit-test ordering.** `MetalView.Coordinator.grabbablePoint`
   became `grabbableTarget`: checks sketch points first (unchanged Phase 5e
   radius/logic), dimensions second (point-to-segment distance against each
   dimension's *current*, possibly-already-offset line). Points-first is
   load-bearing: an inline (offset-0) dimension sits exactly on top of its
   own entity, so without checking points first, grabbing an endpoint to
   drag it (Phase 5e) could ambiguously grab the dimension instead.
3. [x] **Compiles and builds.** `swift test` in `Packages/CadKernel` — same
   70/70 passing (no `CadKernel` changes — dimension position never touches
   the solver or the persisted `Document`). Clean rebuild (no new warnings)
   for both the simulator and Adam's iPhone.

**Still genuinely open:**

- [ ] Same caveat as every gesture-touching phase this session: untestable
  beyond "builds" without Adam's hands on it. Specifically worth his check:
  dragging a dimension away doesn't make its line's own *endpoints* harder
  to grab afterward (the points-first ordering above is the guard against
  that), and that the interaction feels natural rather than fiddly at
  typical zoom levels.
- [ ] `dimensionOffsets` is session-scoped, not part of `Document` — a
  chosen position is lost on relaunch (though it does survive re-opening
  the same sketch later in the same app run, since entity IDs are stable
  and the dict is never explicitly cleared). Persisting it properly would
  need a `CadKernel` model change; not attempted here.
- [ ] Only line-entity dimensions are draggable. Circle/arc radial
  dimensions stay fixed inline — repositioning those is a rotate-around-
  center interaction, not a perpendicular offset, and wasn't asked for.

## Phase 5h — Drag via the dimension label too — STATUS: item 1 implemented; item 2 root-caused and fixed in Phase 5i

Adam tried Phase 5g on-device and found two problems: dragging only worked
by grabbing the dimension line itself, not its label (the pill showing the
value); and separately, on the simulator, the label doesn't actually sit on
its own dimension line.

1. [x] **Drag via the label.** Root cause: the label is a plain SwiftUI
   `Button` in `ContentView`'s overlay, sitting on top of `MetalView` —
   it never receives a raw `UITouch` at all, so none of Phase 5g's
   raw-touch grab machinery could ever see a drag starting there. Rather
   than build a second, approximate screen-space offset calculation for
   the label, `MetalView.Coordinator.sketchPoint(at:in:)` (the exact
   unprojection raw touches already use) is now exposed as a public
   `unprojectToSketchPlane(at:)`, handed to `ContentView` once via a new
   `onUnprojectReady` closure. A new small `SketchDimensionLabelButton`
   view wraps each label with a `simultaneousGesture(DragGesture(...))`
   that converts its own screen position + the gesture's translation back
   to a sketch-plane point through that exact function, then drives the
   *same* `AppModel.sketchTouchMoved`/`sketchTouchEnded` a raw-touch grab
   already uses (new tiny `beginDimensionDrag(for:)` entry point). Taps
   still select the entity for numeric editing, unchanged.
2. [x] **Label not on the line, on the simulator ("even worse" on the
   phone, unconfirmed by screenshot — no screenshot tooling for a physical
   device in this environment).** Root-caused and fixed in Phase 5i below.
   The investigation recorded here was right that the geometry was never
   wrong, and wrong to keep looking inside the geometry — the divergence was
   one layer up, in SwiftUI layout. Original notes, unedited:
   `dimensionLabels` and `dimensionLines` (`AppModel.swift`) both
   call the exact same `lineOffsetEndpoints(a:b:offset:)` with identical
   arguments, so the label's midpoint is provably the same point,
   mathematically, as the dimension line's own midpoint in local
   sketch-plane space — and both go through the same `datum.worldPoint(from:)`
   and the same per-frame projection matrix in `Renderer.draw(in:)`. No
   divergence found in the data flow either: both `renderer.sketchDimensionLabels`
   (read fresh every Metal frame) and the dimension-line GPU buffer are
   updated together, in the same `MetalView.updateUIView` call. Genuinely
   unresolved — worth checking next: does the misalignment happen on a
   *settled* dimension (finger lifted) or only while actively mid-drag
   (finger still down)? That would distinguish a real, persistent placement
   bug from a one-frame-lag artifact that resolves at rest.
3. [x] **Compiles and builds.** `swift test` in `Packages/CadKernel` — same
   70/70 passing (no `CadKernel` changes). Clean rebuild (no new warnings)
   for the simulator; pushed to Adam's iPhone.

## Phase 5i — Dimension label: placement, drag, and the `|<--->|` render — STATUS: placement/render verified by simulator screenshot, drag pending on-device confirmation

Adam, on a landscape iPhone screenshot: the dimension *line* draws
correctly, but the label "isn't showing up correctly, it's not able to be
moved around inside the line, and it renders incorrectly" — wanting
`|<------28.8--------->|`. Three separate bugs behind that one sentence.

1. [x] **The label sits on its line again (Phase 5h's open item 2).** Root
   cause is SwiftUI layout, not geometry: in `ContentView`,
   `.ignoresSafeArea()` sat *above* `.overlay(...)`, so it expanded only the
   Metal view while the overlay stayed laid out in the un-expanded
   safe-area rectangle. `Renderer.project` returns points in the `MTKView`'s
   own bounds, so every label — and the "Extrude / Revolve" pill, which
   shifted with them — drew offset by the safe-area inset. **Measured**, by
   temporarily logging both frames on the iPhone 16 Pro simulator in
   landscape: `MTKView` at `(0, 0, 512, 402)` in window coordinates, the
   overlay at `(62, 0, 450, 381)` — a 62pt rightward shift, which is exactly
   the offset visible in Adam's screenshot. Because it's inset-sized it
   varies per device and orientation, which is why the iPad simulator (small
   top inset, no side inset) looked only slightly off while the phone looked
   badly wrong. Fix: move `.ignoresSafeArea()` below `.overlay` so both
   expand together — re-measured as identical frames.
2. [x] **Dragging the label works.** Two bugs, both in Phase 5h's
   `SketchDimensionLabelButton`. (a) It added the gesture's *cumulative*
   translation to the label's *live* screen position — but the drag moves
   that position, so every frame re-applied the whole translation from an
   already-moved anchor and the dimension ran away off-screen. Now anchored
   to the label's position at drag start. (b) The gesture used the default
   `.local` coordinate space, measured in the very view the drag moves, so a
   label that tracks the finger cancels its own translation out; switched to
   `.global`, whose offset from view space is fixed, so a delta in one is
   the same delta in the other.
3. [x] **"Moved around inside the line."** `dimensionOffsets:
   [SketchEntityID: Double]` became `dimensionPlacements: [SketchEntityID:
   DimensionPlacement]`, carrying both a perpendicular offset (Phase 5g,
   unchanged meaning) and an `alongFraction`. One drag now sets both: the
   annotation moves off the geometry *and* the number slides between the two
   arrowheads, clamped to `0...1` so it can never leave the dimension it
   belongs to. `0.5` (centred) remains the never-dragged default.
4. [x] **Renders as `|<------28.8------>|`.** Added a perpendicular
   terminator bar at each end of an inline dimension line
   (`dimensionTickHalfLength`, 2mm half-height). An offset dimension already
   draws extension lines at those ends and gets no extra tick. The label
   pill went from `.thinMaterial` to opaque with a tinted border, so it
   breaks the line rather than letting it show through the digits.
5. [x] **Verified by screenshot**, not just by build: seeded a rectangle
   sketch (one dimension deliberately offset and slid to `alongFraction`
   0.75) behind a temporary env-var-gated hook, screenshotted the iPhone 16
   Pro simulator, confirmed labels sit on their lines with terminator bars
   and outward arrowheads, then removed the hook. `swift test` in
   `Packages/CadKernel`: 70/70, unchanged (no `CadKernel` changes — dimension
   placement is display-only). Clean simulator build, no new warnings.

**Still genuinely open:**

- [x] The two drag fixes were shipped un-exercised (no touch injection for
  the simulator here) — Adam tested on device and found label dragging still
  dead. Root-caused and fixed in Phase 5j below. The Phase 5i fixes were
  both real, but neither was *the* reason a label wouldn't drag.
- [ ] The "Extrude / Revolve" pill (`centroid + 28pt`) can still cover a
  dimension label — visible in the verification screenshot. It's a plain
  z-order/placement collision in the same overlay, unrelated to the
  coordinate-space bug, and predates it; not touched here.
- [ ] The gap the number sits in is the opaque pill, not a real break in the
  polyline. A true break would have to be computed in screen space (the text
  is a fixed on-screen size while the line is world-space), which means
  splitting the dimension polyline in `Renderer` rather than `AppModel`;
  deliberately not attempted.
- [ ] `dimensionPlacements` inherits Phase 5g's session-scoping — a chosen
  position is still lost on relaunch.

## Phase 5j — The label drag was never wired up at all — STATUS: root cause proven on simulator, on-device confirmation pending

Adam, on the Phase 5i device build: "I can drag the lines up and down but if
I grab the label itself it won't drag. I can click the label and change the
value." A clean split — the raw-touch path (Phase 5g, grabbing the dimension
*line*) works; the SwiftUI label path (Phase 5h) does not; and tapping the
label works, so touches do reach it.

1. [x] **Root cause: `unproject` was nil for the entire session.** Proven,
   not guessed: a temporary on-screen readout of
   `unprojectToSketchPlane == nil`, screenshotted on the simulator, read
   `DIAG unproject NIL`. Phase 5h handed the unprojection to `ContentView`
   by calling `onUnprojectReady?(...)` from inside `MetalView.makeUIView`,
   whose closure assigned to a `@State` property — but `makeUIView` runs
   *during* SwiftUI's view update, where a state write is undefined and in
   practice silently dropped. So `unprojectToSketchPlane` stayed nil
   forever, `currentSketchPoint` returned nil on every drag frame, and
   `onChanged` bailed before touching the model. Tapping was unaffected
   because it never calls the unprojection. This also explains why Phase
   5i's two drag fixes (anchor, `.global` space) changed nothing observable:
   both are downstream of a value that never arrived.
2. [x] **Fix: a plain reference box, read at gesture time.** New
   `SketchPlaneUnprojector` (`MetalView.swift`) is written by
   `updateUIView` — safe, because it's not SwiftUI state and invalidates
   nothing — and read lazily inside the gesture callback rather than
   captured at view construction. `ContentView` holds it in `@State` purely
   so one instance survives body re-evaluation. `onUnprojectReady` is gone.
   Re-measured with the same on-screen readout: `DIAG unproject OK`.
3. [x] **Hardened the gesture while in there.** Phase 5h's `Button` +
   `.simultaneousGesture(DragGesture)` pair had two gestures racing for one
   touch — behaviour that varies with SwiftUI version and enclosing button
   style, and impossible to rule out from here without touch injection.
   Replaced with a single `DragGesture(minimumDistance: 0)` on a plain
   `Text` pill that discriminates tap from drag by distance (4pt), calling
   `selectSketchEntity` on a tap and driving the drag otherwise. Boring and
   deterministic. Note this was *defensive*: unlike item 1 it was never
   proven to be broken, and it is not the fix that mattered.
4. [x] **Verified as far as this environment allows.** `DIAG unproject OK`
   on the simulator; clean device build; 70/70 `CadKernel` tests unchanged
   (no `CadKernel` changes). Installed and launched on Adam's iPhone.

**Still genuinely open:**

- [ ] The actual drag gesture is *still* unexercised here — the fix removes
  the proven blocker and the plausible one, but "the label now moves when
  dragged" has not been observed by anyone yet. Adam's hands remain the
  only test.
- [ ] Lesson worth keeping: two rounds of this bug were shipped on
  "compiles + reasoning" alone. The on-screen-readout trick used here
  (render the suspect value, screenshot the simulator) tests non-touch
  state cheaply and should be the first move next time, not the third.

## Phase 6a — Multi-region sketches, face selection, sidebar extrude tool — STATUS: verified on simulator, on-device confirmation pending

Adam: "change it so the extrude button isn't in the 3d view. Instead the
side bar should have a tool for extrude/revolve that unghosts when it's
applicable. I also should have to select the face I want to extrude because
I should be able to have multiple faces in a sketch and they might want
different extrude amounts."

Three asks, but the third is the one with teeth: `SketchProfileBuilder`
supported *exactly one* closed loop, and `AppModel` allowed *exactly one*
staged body. Both had to go.

**Decision taken with Adam before building** (asked, three options offered):
extruding face A then face B leaves **several staged bodies** in flight, to
be combined when the user chooses — rather than auto-joining each extrude
into the tip, or forcing one to be resolved before the next.

1. [x] **Multi-region decomposition (`CadKernel`).** `SketchProfileBuilder
   .buildRegions(sketch:solved:)` walks *every* closed loop out of the
   entity set, instead of demanding the pieces form exactly one. Each
   standalone circle is its own region; mixed circle-plus-rectangle content
   is now legal (it used to be rejected outright). Anything not part of a
   closed loop — an open chain, a dangling line — still throws, since a
   half-drawn sketch has no well-defined regions and guessing would hide the
   mistake. Nesting is deliberately *not* interpreted: a loop drawn inside
   another is a second region, not a hole, because `Shape.face` doesn't take
   inner wires in v1.
2. [x] **Naming a region: `SketchRegionRef`, a seed point.** Not an index
   (reshuffles), not the bounding entity set (breaks the moment a region is
   split or re-drawn) — a point *inside* the region, re-resolved against the
   current solved geometry on every evaluation. Same fuzzy-reference
   philosophy as `JunctionRef.nearPoint` (SS3.4), and it falls out of the
   interaction for free: the tap that selects a face *is* the seed point.
   It fails only when the point genuinely stops being inside any region,
   which is exactly when the reference has stopped meaning anything.
3. [x] **`Operation.extrude`/`.revolve` carry `region: SketchRegionRef?`.**
   `nil` means "the sketch's only region" — the pre-6a behavior, and what
   an older document decodes to. **Verified, not assumed:** a test decodes a
   hand-written legacy `extrude` JSON with no `region` key and asserts it
   comes back with `region == nil` and its other fields intact, so existing
   autosaves don't die on load.
4. [x] **Several staged bodies.** `stagedBody: FeatureStep?` →
   `stagedBodies: [FeatureStep]`; `isPreviewingStagedBody: Bool` →
   `previewingStagedBodyID: NodeID?`. Combine/discard/preview are per-body.
   `findOrphanNode` → `findOrphanNodes`, sorted by node ID so the sidebar
   list doesn't reshuffle on every rebuild (`Document.nodes` is a
   dictionary).
5. [x] **All staged bodies are actually drawn.** Not in the original ask,
   but without it the feature is half-blind: extrude face A (becomes the
   tip, visible), extrude face B (staged, *invisible*) is not a working
   answer to "two faces at different depths." Two parts: `Evaluator` only
   walks out from `Document.roots`, so a display-only copy of the document
   roots every drawn body (the saved document still roots the tip alone,
   which is what `FeatureTimeline.linearize`/`findOrphanNodes` read); and
   the tessellated meshes/edge sets are concatenated, renumbering face and
   edge IDs so they stay unique. The tip keeps the *low* ID range and
   `pickableEdgeIndexLimit` marks where it ends, so a tap on a staged body's
   edge can be told apart in `handlePick` and never becomes a fillet target
   on the tip.
6. [x] **Tap a face to select it.** `MetalView.Coordinator.handleTap` is the
   only tap path that reaches the App layer in Select mode (the raw-touch
   stream claims a touch there only when it lands on something grabbable),
   so region selection hangs off it. Tapping inside a closed region selects
   it; tapping anywhere else deselects.
7. [x] **The selection is visible.** New `lineKind == 5` draws the selected
   region's boundary in green. This needed a second depth-stencil state:
   the highlight traces the *exact same geometry* as the sketch strokes it
   highlights, so under the shared `.less` state it lost the depth test at
   every pixel and was completely invisible — caught on the simulator, not
   by reading the code. `.lessEqual` plus drawing last (and a wider line)
   fixes it.
8. [x] **The tool moved to the sidebar, ghosted until applicable.** The
   in-viewport pill and its whole supporting cast are gone:
   `sketchProfileOutline`, `profileSelected`, `ProfileOutlineOverlay`,
   `onProfileOutlineProjected`, and the per-frame outline projection in
   `Renderer.draw`. The sidebar tool is disabled unless a region is
   selected, and says *which* reason it's disabled — "no closed region yet"
   vs "tap inside a face to select it" — since a permanently greyed button
   with no explanation is what makes an app feel broken.
9. [x] **Extruding no longer ends the sketch.** It used to `cancelSketch()`.
   Extruding region A and then region B only works if the sketch is still
   open to select B in, so the sketch stays active and re-uses the same
   `SketchID`; "Finish Sketch" is what leaves sketch mode now.
10. [x] **Verified on the simulator by screenshot**, via a temporary
    env-var-gated seeded sketch (two disjoint rectangles), since this
    environment has no touch injection: two faces extruded to 10mm and 30mm
    both render as separate solids at their own depths; the selected face
    highlights green while the other stays blue; with nothing selected the
    tool is greyed out with the "tap inside a face" hint. Seed removed.
    `swift test`: 83/83 (70 existing + 13 new `SketchRegionTests`). Clean
    simulator and device builds, no new warnings.

**Still genuinely open:**

- [ ] Not tested on device by anyone yet — in particular whether tapping a
  face is *comfortable* at typical zoom, and whether tap-to-deselect fights
  with the existing tap-to-pick-an-edge behavior when a solid overlaps the
  sketch plane.
- [ ] Nested loops are separate regions, not holes. Drawing a circle inside
  a rectangle and extruding gives two overlapping solids, not a plate with
  a hole — the subtract has to be done by hand via the staged-body boolean.
  Real hole support needs `Shape.face` to accept inner wires.
- [ ] A staged body still can't be filleted/chamfered before being combined
  (unchanged Phase 5 scope), and `pickableEdgeIndexLimit` now enforces that
  explicitly rather than leaving it to chance.
- [ ] `Profiles` lists a sketch until *any* region of it is extruded, then
  hides it. With multi-region sketches "consumed" isn't really binary any
  more; re-opening such a sketch to extrude a third region means going
  through the feature's own pencil (`editSketchFeature`) instead.
- [ ] The region seed point is stored in the operation, so it *is*
  persisted — unlike `dimensionPlacements`, which remains session-only.

## Phase 6b — Sketch on a face, extrude or cut with it — STATUS: verified on simulator, on-device confirmation pending

Adam: "implement the ability to draw a sketch on top of an extruded surface.
I should then be able to extrude or do subtractions with the new sketch."

This was in the backlog below as explicitly-not-v1, on the grounds that it
"reintroduces the topological-naming problem the whole document model was
designed to avoid" (design doc §15 open question 5). That premise turned out
to be wrong, and the document model already contained the counter-argument:
`JunctionRef.nearPoint` names an *edge* without a topological ID, and
Phase 6a's `SketchRegionRef` names a *region* the same way. A face can be
named the same way too, so nothing here stores a persistent face name.

1. [x] **`FaceRef`: a point *and* a direction.** A point alone is not enough,
   and this is the one non-obvious thing in the whole phase. Growing a
   40×30×20 box to 35 tall leaves the old top-face centroid exactly 15mm from
   the new top face **and** exactly 15mm from two of its side faces — a
   three-way tie that nearest-by-distance resolves arbitrarily, and which in
   practice moved a boss from the top of the part onto its side. Caught by
   the resize test, not by reading the code. A face's *direction* barely
   moves under the edits this reference has to survive, so
   `k_planar_face_at_point` filters by normal first (within 15°) and uses
   distance only to break ties among faces already pointing the right way.
   Non-planar faces are excluded from the search rather than rejected once
   picked, so a curved wall can't steal the reference from the flat face it
   was taken from.
2. [x] **The frame is derived from the normal, never from OCCT.**
   `Datum.init(origin:normal:)` picks the world axis least parallel to the
   normal (fixed X, Y, Z order) and projects it in. Using `gp_Pln`'s own
   `XDirection` would have been one line, and would have silently rotated
   every stored 2D point whenever a rebuild re-created the face, because that
   direction is a surface-parametrization detail. The origin is `FaceRef
   .point` *projected onto the resolved plane*, not the live centroid: that
   makes it a pure function of stored data plus the plane, so it follows the
   face when the face moves and stays put when the face is merely resized
   around it.
3. [x] **The dependency joins the graph.** An extrude whose sketch sits on a
   face depends on that body, but its `Operation` names only a `SketchID` —
   the link is only visible to the `Document`, since sketches live in a side
   table. Hence `Document.dependencies(of:)`, which `Evaluator` hashes
   against instead of `Operation.referencedNodeIDs`. Without it, resizing the
   base body served a stale cached solid. Node *classification*
   (staged vs. consumed) deliberately still uses the operation's own
   references: a body whose face something is sketched on has not been
   consumed and keeps its place in the timeline.
4. [x] **Three real bugs found on the way, all pre-existing.** Worth listing
   because none of them were visible from reading the code that contained
   them:
   - `BRepBuilderAPI_GTransform` re-approximates every surface it touches, so
     **no shape in any document had an analytic planar face at all** — a
     `Shape.box` has 6, the same box through an *identity* `.placement` had
     0. Rigid matrices now go through `gp_Trsf`/`BRepBuilderAPI_Transform`.
     This one also quietly improves fillet robustness and STEP quality
     everywhere, since analytic surfaces survive placement now.
   - **Every boolean was failing with `.missingNode`**:
     `combineWithStagedBody` dropped the tool body from `stagedBodies`
     without putting it anywhere `makeDocument` would find it.
   - **Sketch content wasn't in the content hash**, so re-dimensioning a
     profile alone re-served the cached solid.
5. [x] **Drawn a hair off the surface, built exactly on it.** Strokes,
   grid, dimensions, and the region highlight all sit exactly where the face
   triangles are and z-fought. The App layer draws against the plane lifted
   0.1mm along its own normal; the document and `Evaluator` use the true
   plane. `Datum.offsetAlongNormal` is safe precisely because a normal-ward
   origin shift cancels out of `localCoordinates` — the same 2D point means
   the same thing in both frames, so there's no second coordinate system to
   keep in sync.
6. [x] **Cut is one gesture, not three.** `extrudeResult`
   (New Body / Join / Cut) appends the extrude and the boolean together, so
   one undo takes back the whole intent. `extrudeDirection` became real (it
   was hardcoded `.positive`): on a face, `.positive` is the outward normal,
   so Join adds a boss and Cut drives into the material. Picking Cut flips
   the direction for you, and the sidebar warns if you override it into a
   combination that would remove nothing.
7. [x] **Verified on the simulator by screenshot and by numbers**, via a
   temporary seeded path (removed): a sketch open on a box's top face; Join →
   a fused boss, bbox z 0..32 on a 20-tall box; Cut → a pocket, outer
   envelope unchanged at z 0..20, 11 faces. `swift test`: 104/104 (83
   existing + 21 new `FaceSketchTests`). Clean simulator and device builds.

**Still genuinely open:**

- [ ] Not tested on device by anyone yet — in particular whether tapping the
  face you meant is comfortable at typical zoom, given a face pick and an
  edge pick come from the same tap.
- [ ] Rotating the base body more than 15° would fail to re-resolve a face
  reference rather than following it. Nothing in v1 can rotate a body
  (`.transform` has no UX), and the failure is loud rather than silent, so
  this is a documented limit rather than a bug — revisit if a transform UI
  ever lands.
- [ ] Only the tip is sketchable; a staged body's faces are drawn but not
  offered, matching the existing fillet rule.
- [ ] The 200mm sketch grid, unchanged since Phase 5b, is visually heavy when
  it's seated on a 40mm part's own face rather than lying under it at Z=0.
  Worth scaling to the part, but that's a Phase 6 polish item, not this one.
- [ ] Nesting is still not holes (unchanged Phase 6a limit) — a circle inside
  a rectangle is a second region. Cutting one with the new Cut tool is now
  the practical workaround, which takes most of the pressure off `Shape.face`
  ever accepting inner wires.

## Phase 6h — Panel fixes, tabbed inspector, confirmable numbers — STATUS: verified on simulator (build + screenshot), on-device confirmation pending

From Adam's first real-use notes.

1. [x] **"Closes the side menu":** removed the panels' swipe-to-hide gesture. *This was
   not the cause of the segmented controls failing* -- see Phase 6k.
2. [x] Right panel is four tabs (Tool / Features / Extrusions / Info).
3. [x] `NumberField`: check button while focused, commit on blur; used everywhere
   `labeledField` was.
4. [x] Tap the number under the extrude arrow → popover to type the distance.
5. [x] "mm" badge.

**Still genuinely open:**

- [ ] None of the touch interactions were exercised (no touch injection here): the
  segmented controls, the keypad check button, the popover. Needs Adam on device.
- [ ] Commit-on-blur depends on the field writing its parsed value before the focus
  change lands; handled with a one-runloop delay, but unproven on device.
- [ ] The 22pt panel tabs and the new mm badge on the phone's cutout/safe area not
  checked beyond one simulator screenshot.

## Phase 6i — Move a body — STATUS: verified through the real `AppModel` on the simulator, on-device confirmation pending

1. [x] Move tool: pick a body, drag X/Y/Z arrows or type offsets. Built on the existing
   `Operation.transform`; repeated moves edit one node. Drag = one undo step.
2. [x] Picks resolve to bodies via per-body face/edge index ranges in the merged mesh.

**Still genuinely open:**

- [ ] Arrow drag and popover untested on device.
- [ ] Translation only -- no rotate/scale. Face-seated sketches on a *rotated* base body
  would still fail to re-resolve (the Phase 6b limit); translation does not trigger it
  because moves are appended after the features that reference the body.
- [ ] A body already merged by a Join/Cut can't be moved on its own.
- [ ] Arrow anchors come from the re-tessellated mesh, so they trail the body by a frame
  mid-drag.

## Phase 6j — Measurements — STATUS: verified through the real `AppModel` on the simulator, on-device confirmation pending

1. [x] 3D Measure tool between flat faces / edge midpoints, orange (between bodies, editable
   -- moves the second body) vs teal + lock (same body, fixed). Persisted in the document.
2. [x] Kernel `MeasurementResolver` (6 tests): follows a body through moves, merging makes
   measurements fixed, old documents load.
3. [x] Sketch point-to-point dimension (Dimension tool: tap two points; label editable like a
   line length; delete). Uses the existing planegcs `.distance` constraint.

**Still genuinely open:**

- [ ] No vertex picking; curved faces not measurable; the value is plane/midpoint distance,
  not a true minimum distance (OCCT `BRepExtrema` was not wired -- the geometry needed is
  already in the picks, and a bridge call is a bigger change than the planes warrant for
  boxes/extrusions).
- [ ] Measurement lines are depth-tested, so one can hide behind a body.
- [ ] Editing a sketch point-to-point dimension re-solves with planegcs, which satisfies it by
  moving whichever points it likes -- in the test, two un-dimensioned lines both changed
  length (10/10 -> 8.6/6.4) rather than one sliding. Dimension the lines too to pin them.
- [ ] The sketch Dimension tool relies on both the raw-touch and tap paths reaching the app for
  a tap on a point (de-duplicated by a 0.35s window); only exercised via direct calls.
- [ ] Pill tap/popover and on-screen picking untested on device.

## Phase 6k — Segmented controls that work — STATUS: fixed and UI-tested on simulator, on-device confirmation pending

1. [x] Every SwiftUI segmented `Picker` ignored selection (reproduced with XCUITest);
   replaced with `SegmentedButtons`. UI tests added (`UITests/`, `CadAppUITests` target).

**Still genuinely open:**

- [ ] Root cause of the Picker failure is unknown; other SwiftUI controls (Toggle, Menu)
  haven't been checked and none are used yet.
- [ ] Extrude-arrow drag and the Move arrows aren't UI-tested.

## Phase 6l — Bug pass — STATUS: fixed and UI-tested on simulator, on-device confirmation pending

From Adam (2026-10-24): "if I extrude a face I can't select an extruded face
and then draw on top of it", and "if I draw a small circle the UI radius
overlaps the entire thing". Details in CHANGELOG.md.

1. [x] **Sketch on an extruded face.** Reproduced by UI test: the extrusion
   was staged (New Body default) and face picks only took the tip's faces.
   Picks now resolve to whichever drawn body owns the face, against the exact
   shape tessellated; Join/Cut on a staged body's face combine with that body.
   The extrude arrow no longer blocks the face: any canvas tap or starting a
   sketch puts it away, and a non-drag tap on it goes through to the canvas.
2. [x] **Dimensions sized in screen space** (`CadKernel.DimensionLayout`):
   small circles/short lines get arrows outside and the label moved clear;
   re-laid out on zoom.
3. [x] Labels pass touches through while a draw tool is armed.
4. [x] Tap-vs-stroke ~8pt on screen, so taps don't commit tiny entities.
5. [x] Picks used the newer shape against the older mesh -- fixed with (1).
   Undo/redo with a sketch open now closes it if its body is gone. Edges do
   *not* crowd small faces (2pt in the pick buffer). **Found on the way:**
   grid/axis/sketch/dimension lines blanked the pick buffer where they crossed
   a face (now masked off), and the canvas tap recognizer cancelled strokes
   that paused before moving (now off while drawing).

**Still genuinely open:**

- [ ] Nothing here confirmed on device. The tap-recognizer stroke cancel was
  only seen with XCUITest's synthetic drag.
- [ ] Not test-covered: the pick-buffer overlay fix, re-layout on pinch.
- [ ] Undo is off screen at the bottom of the rail on a phone (the UI test has
  to scroll to it) -- U2's top bar.
- [ ] The tap-through sends the arrow's *centre* to the canvas, not the exact
  touch point (within 22pt) -- fine for picking a face, imprecise for an edge.
- [ ] The label-fits check uses an estimated pill width (6.5pt/char + 14).

---

## UI redesign — Phases U1–U7

Brings the app in line with the UI design doc (see top of file). Measured
against it today: canvas ≈57% of the screen on Adam's iPhone 14 Pro in
landscape (112pt rail + 250pt inspector) vs a ≥85% target; tool-then-
geometry instead of select-then-act; single selection; undo buried in a
scrolling rail; a "staged body" concept the doc doesn't have; a separate
Dimension mode; plain number fields.

**Decided deviations from the UI doc (Adam, 2026-10-24):**

1. **Hand roles without a Pencil.** The doc's "fingers navigate, pen creates"
   leaves a Pencil-less device unable to draw. A **Finger-only** input preset
   (automatic until a Pencil touch is seen, overridable in settings) keeps
   today's behavior: with a draw tool armed one finger draws and two fingers
   navigate; otherwise one finger orbits. **Touch + Pen** follows the doc.
2. **Tool panel on iPhone.** Floating next to the selection on iPad; a short
   bottom sheet on iPhone, where a floating panel would cover the model.
   Prototype both before locking in.

**Status (2026-10-25):** U1-U7 implemented (order: U6, U1, U2, U3, U4, U5,
U7 -- see U6). Kernel 198 tests, simulator UI 23 tests; nothing yet
confirmed on device.

**Out of scope for now** (doc sections deferred, not dropped):
Visualization and 2D Drawings workspaces, AR, desktop mouse/trackpad presets,
Section View and Saved Views, Sweep/Loft/Shell (already backlog). ⚠ items --
box select, typing a length mid-stroke, gizmo rotation rings, History
relevance filters -- get a prototype before they're spec.

Per this project's testing rule, all new pure logic (selection rules, tool
registry ranking, expression parsing, interaction state transitions) lives
in the `CadKernel` package so it runs headlessly; gestures/layout get
`CadAppUITests` coverage where possible and a manual on-device checklist
regardless.

## Phase U1 — Selection, tool registry, input presets — STATUS: implemented, kernel- and simulator-UI-tested, on-device confirmation pending

Mostly invisible; everything after builds on it. Done after U6 (see there).

1. [x] **Selection model** (`CadKernel.Selection`): one typed multi-selection
   of bodies, faces, edges, planes, sketch regions, lines, circles, points and
   dimensions. Tap toggles, tap on empty canvas clears, double-tap promotes
   face -> body; sketch and model items never mix; picking a part of a body
   that's selected whole refines to the part. Faces/edges are remembered by
   centroid/midpoint (planar faces also by normal) and re-found after every
   rebuild. Replaces `selectedFace`, `pickedEdgePoint(s)`, `moveTarget`,
   `measureFirst`, `selectedSketchEntity`, `selectedRegion`,
   `selectedPointDimension`. The model draws the selection with a new
   selection buffer in the shaders (face-id and edge-index ranges; a body is
   its face range). Bodies can be selected from the Features list too.
2. [x] **Tool registry** (`CadKernel.ToolRegistry`): every tool as
   `{ id, accepts: [SelectionPattern], priority, isDefault, isModal, group }`,
   ranked by priority plus `8 * log2(1 + uses)` (persisted per tool); top 5
   shown, rest under More; the default is the highest-*priority* default
   (usage never picks it). The inspector's "Tools" page lists the immediate
   tools the registry offers for the selection (Union/Subtract/Intersect,
   Select Body, Hide, Delete) -- U3 turns that into the Smart menu.
3. [x] **Interaction state machine** (`CadKernel.InteractionMachine`): idle /
   selecting / tool-active / sketch(pen) / handle-drag, with refused
   transitions instead of half-applied ones. Replaces `moveToolActive`,
   `measureToolActive`, `isChoosingSurface` (= Sketch tool active),
   `pointDimensionMode` (retired, see below) and `toolMode` (now a view of the
   armed pen).
4. [x] **Intent layer + presets** (`CadKernel.IntentMapper`): `orbit`, `pan`,
   `zoom`, `select`, `selectUpward`, `lookAt`, `drawStroke`, `dragHandle`.
   `MetalView` describes each gesture and does what the mapper says --
   which recognizers are on, which touches the raw stream claims, what a tap
   means. Touch + Pen and Finger-only presets plus Automatic (Finger-only
   until a Pencil touch is seen), and a twist-orbits setting, in Info.
   New double-tap recognizer (no single-tap delay: the single taps a
   double-tap delivers first don't matter to what it does).

**Pulled forward from U4:** selection-based sketch dimensions. The Dimension
mode is gone: one line -> Length, one circle -> Radius, two points ->
Distance, a dimension label -> that dimension, with Remove. Constraint tools
on the sketch selection: Horizontal, Vertical, Parallel, Perpendicular,
Equal, Coincident, Concentric -- applied only if the sketch still solves.
Tangent isn't offered: the solver bridge has line-arc and arc-arc tangency
only, and nothing draws arcs.

Kernel: 27 tests (`InteractionModelTests`). UI: `SelectionUITests` -- tap
toggles / empty tap clears / double-tap selects the body; dimension field
follows the selection and suggests constraints; Touch + Pen orbits on a
one-finger drag with Line armed where Finger-only draws.

**Still genuinely open:**

- [ ] Nothing confirmed on device -- in particular the Pencil paths (pen
  double-tap select upward, pen drag on a point) have no simulator coverage.
- [ ] Finger double-tap selects upward for now; U4 makes it "look at and
  sketch" on a flat face.
- [ ] A selected point dimension's label isn't highlighted in the canvas
  (the inspector shows it).
- [ ] **Found while testing:** `DimensionLabelTests` (6l) searched static
  texts beginning with "R" and matched the rail's "Revolve", never the radius
  label; fixed (labels are buttons) and it passes against the real label.

## Phase U2 — Screen layout — STATUS: implemented, simulator-UI-tested (iPhone + iPad), on-device confirmation pending

The canvas fills the screen; everything else floats over it in small
clusters (top-left menu, top-right actions, left rail, bottom-right view
controls) instead of full-width bars or side panels.

1. [x] **Top bar:** menu (Clear All, input preset, twist-orbits, panel
   style), units badge, undo/redo always visible, Export menu (STEP/STL),
   sidebar toggle. While sketching the centre shows the sketch's Cancel (asks
   first if it has anything in it) and Finish/Update -- pulled forward from
   U4 item 5. A status toast under it carries messages that used to live in
   the inspector (e.g. "Undo removed the body this sketch was drawn on").
2. [x] **Slim icon rail** (48pt) with four flyouts listing `ToolRegistry`
   tools: Sketch (Sketch; in a sketch: Select/Line/Rect/Circle), Create (Box,
   Cylinder, Plane), Modify (Fillet, Chamfer, Union/Subtract/Intersect; in a
   sketch: Extrude/Revolve), Arrange (Move, Measure). A tool that can't act
   on the selection is ghosted. Push/Pull arrives in U5.
3. [x] **Right sidebar:** Outliner (bodies: select, show/hide, rename, zoom
   to, delete; sketches: edit, delete unused; planes: select, rename,
   delete) + History (every step in order, remove, edit sketch, open an
   extrusion) -- U6 item 2's Outliner. Collapsed by default; slides over the
   canvas. Replaces the Tool / Features / Extrusions / Info tabs.
   **Construction planes** (Create > Plane): parallel to the selected flat
   face or plane (else XY) at an offset; drawn as an outline, tappable,
   sketchable; can't be deleted while a sketch sits on one.
4. [x] **View controls:** Home (iso, framing the model), Views
   (Top/Front/Right/Iso), Perspective/Orthographic; animated. The camera is
   now **Z-up** -- before, it orbited around Y, so the "Top (XY)" plane faced
   the viewer like a wall. The first body (or a loaded document) is framed
   on screen automatically. Camera maths in `CadKernel.ViewMath` (tested).
5. [x] **Canvas share** (screen minus chrome, nothing selected, measured by
   `LayoutUITests`): **93.9%** on the iPhone 17 Pro simulator (874x402),
   **97.9%** on the iPad Pro 11" (M4) simulator (1210x834). The iPhone 14 Pro is
   852x393 with the same chrome, so ~93.7%. With a tool's panel open the
   bottom-sheet row covers roughly another 15-20% of the iPhone screen.

**Tool panel (U3 item 2, done here since the inspector it replaces went):**
floating 300pt column beside the selection on iPad; on iPhone a bottom
sheet laid out as **one short row** (sections side by side, scrolling
sideways), hugging its content (~70-110pt) -- switchable in the menu
(deviation 2 says prototype both).

**Found while testing:**
- Plain-style buttons hit-test only the glyph's drawn pixels, so an outline
  icon (the sidebar toggle) ignored a tap on its hollow middle -- seen on the
  iPad simulator. Every chrome button now takes the whole cell.
- Sketch hit radii had millimetre floors (2mm snap, 3mm grab/hit, 1mm tap):
  zoomed out on a 4mm circle its whole inside was "the centre point", so its
  region couldn't be picked; zoomed in, short strokes counted as taps. All
  are screen-sized now.
- A fixed-height bottom sheet either cut content off or covered the middle
  of the model; the sheet is now one short row that hugs its content.
- Settings persist in UserDefaults across launches, so one failed test
  changed the next test's preset. `-freshSettings` / `-inputPreset` for UI
  tests; picking from a SwiftUI Menu times out under XCUITest, so tests set
  the preset by launch argument.

**Still genuinely open:**

- [ ] Nothing confirmed on device; the bottom sheet vs floating panel choice
  for iPhone needs Adam's eyes.
- [ ] A construction plane made from a face stays where the face was.
- [ ] Rename uses an alert; no drag-to-reorder or folders in the Outliner.
- [ ] Selection actions sit in a bar along the bottom until U3's Smart menu.

## Phase U3 — Smart menu, floating tool panel, numpad — STATUS: implemented, kernel- and simulator-UI-tested, on-device confirmation pending

1. [x] **Smart menu** from the U1 registry, in both the model and a sketch:
   the top 5 tools for the selection plus "More", and the selection's name.
   Face -> Sketch, Plane, Select Body; body -> Move, Fillet, Chamfer, Hide,
   Delete; two bodies -> Union / Subtract / Intersect, Measure; edges ->
   Fillet, Chamfer; two faces/edges -> Measure; sketch line -> Dimension,
   Horizontal, Vertical, Delete; two lines -> Parallel, Perpendicular, Equal;
   region -> Extrude, Revolve. **Default tools start on their own** (one body
   -> Move); an auto-started tool ends as soon as the selection stops
   fitting it and doesn't change what a tap does meanwhile -- picking a face
   after a body still picks the face; picking the tool explicitly keeps it.
   **Deviation from the plan:** the menu sits on an edge of the canvas, not
   next to the selection -- placed under the selection it covered the model
   exactly where the next tap went (found by UI test: a second tap on a face
   pressed its "Sketch"). Bottom centre (the doc's screen-anatomy sketch)
   with the floating panel; top centre, under the top bar, with the iPhone
   bottom sheet -- stacked above the sheet it landed across the middle of
   the 381pt-tall safe area (found the same way: a tap on a face pressed
   "Chamfer").
   **Move's arrows pass a tap through** to the canvas (as Phase 6l did for
   the extrude arrow): with Move starting by itself on a selected body, its
   Z arrow sat on the top face the next tap was for.
2. [x] **Tool panel** -- done in U2 (floating on iPad, one-row bottom sheet
   on iPhone).
3. [x] **Numpad with calculator:** every number field is a button that opens
   a numpad: digits, + - x /, brackets, cm / in, backspace, a live "= value
   mm" (or why it isn't a number), Set. `CadKernel.ExpressionEvaluator`
   (4 tests): arithmetic with precedence, brackets, unary minus, mm/cm/m/
   in/"/ft/' suffixes on any number or bracket, a decimal comma, × ÷ −.
   Replaces `NumberField` and `DistancePopover` (the extrude arrow's,
   Move arrows' and measurement labels' readouts open the same pad).
4. [x] Every tool is on the Smart menu (when the selection fits) and the
   rail. The sketch panel's constraint buttons moved to the Smart menu.
   Command search and iPad-keyboard hotkeys are a follow-up, as planned.

**Found while testing:** a double-tap also delivers two single taps, in no
fixed order; when the second came after the double-tap it undid the
promotion to body. Single taps right after a double-tap are now dropped.

**Still genuinely open:**

- [ ] Nothing confirmed on device. The numpad is touch-only -- a hardware
  keyboard can't type into it yet.
- [ ] Auto-starting Move on every body selection may be too eager on a phone
  (its sheet takes the bottom row); Adam to judge.
- [ ] "More" uses a SwiftUI Menu, whose items XCUITest can't drive reliably,
  so it has no UI test.

## Phase U4 — Sketching flow — STATUS: implemented, kernel- and simulator-UI-tested, on-device confirmation pending

1. [x] **Double-tap a flat face** (finger) -> the camera animates to look
   straight at it and a sketch opens on it; same for a construction plane,
   and for the ground grid (within its 100mm extent). A curved face or an
   edge selects upward instead. Looking at a plane that faces up or down
   turns the view so the plane's X axis reads left to right
   (`ViewMath.azimuth(puttingOnScreenRight:)`) -- keeping the iso turn left
   the grid at 45 degrees, and a screen-horizontal stroke wasn't horizontal.
   The surface chooser stays as the rail's route.
2. [x] **Line is the default pen** when a new sketch opens; a sketch
   re-opened for editing starts in Select.
3. [x] **Selection-based dimensions** -- done in U1 for one line / one
   circle / two points; U4 adds **two lines**: the distance between them
   when parallel (a new point-to-line distance constraint), else the angle
   (degrees in the field, the constraint keeps the lines' turn direction).
   Both draw labels (an arc for the angle) that select the dimension when
   tapped. The solver bridge gained point-line distance and tangency with
   full circles (line-circle, circle-circle, circle-arc), so **Tangent** is
   back on the Smart menu. 6 kernel tests.
4. [x] **Constraint glyphs**: H, V, parallel, perpendicular, tangent, equal,
   coincident, concentric next to each constrained entity (stacked when one
   carries several; `CadKernel.ConstraintGlyphs`), and faint ones on a line
   being drawn showing what it will infer. Tap a glyph to select the
   constraint; Delete on the Smart menu takes it off.
5. [x] Finish / Cancel on the top bar with a confirm before discarding a
   non-empty sketch -- done in U2. "Tap-away to finish" isn't built: a tap on
   empty canvas clears the sketch selection, and making it also end the
   sketch would collide with that.

**Found while testing:** an inline dimension lies on its line, so tapping a
line in Select grabbed its dimension, and a grab that didn't move selected
the dimension alone -- tapping lines could never build up a multi-selection.
A still grab now counts as a tap on the line.

**Still genuinely open:**

- [ ] Nothing confirmed on device.
- [ ] No arc tool, so arc tangency is solver-only.
- [ ] Glyphs for the many structural coincidences (a rectangle's corners)
  aren't shown -- those aren't constraints.
- [ ] Typing a length mid-stroke (doc ⚠) isn't built.

## Phase U5 — Drag-glyph extrude, push/pull — STATUS: implemented, kernel- and simulator-UI-tested, on-device confirmation pending

1. [x] **Select a region -> drag glyph** (doc SS6): an arrow on the selected
   region of the open sketch; dragging it extrudes live -- on a body's face
   out **joins** and in **cuts**, on a plane it's a **new body** either way
   (`ExtrudeResult.auto`, the new default; Auto / New Body / Join / Cut in the
   panel overrides it). The readout next to the arrow shows the value; tap it
   to type one. Each drag is one undo step that re-applies from a snapshot of
   the document, so crossing zero (join turning into cut) is just a different
   result. The panel's typed path stays.
2. [x] **Push/pull a body face with no sketch:** `Operation.pushPull(node,
   point, normal, distance)` -- the face re-found by point + normal at every
   evaluation, swept along its normal, unioned (out) or subtracted (in); 7
   kernel tests (volumes, a side face, an upstream resize, history removal,
   JSON). Selecting one flat face starts Push/Pull (its registry default)
   with an arrow; dragging or typing sets the distance, re-dragging edits the
   same step; it's an ordinary history step (U7's "direct edits land as
   steps").
3. [x] **The glyph never sits on the face it drives:** it's placed beyond
   the face's projected outline (the renderer reports how far the outline
   reaches on screen), on the other side if that's off screen, and kept clear
   of the chrome (top bar, Smart menu, rail, iPhone tool sheet). Supersedes
   6l's fixed 50pt standoff. A tap that doesn't drag still goes through.

**Found while testing:** the readout sat inside the arrow, so tapping it also
fired the arrow's tap-through -- which, landing on the face, deselected it
and ended the tool before the typed value arrived. The arrow and its readout
are siblings now. Numpad keys got ASCII identifiers ("key.minus"): XCUITest
couldn't find "key.−".

**Still genuinely open:**

- [ ] Nothing confirmed on device -- especially how the glyph placement feels
  with big faces close up.
- [ ] Revolve has no glyph (the panel does it).
- [ ] Push/pull only takes flat faces; offsetting a curved face isn't built.

## Phase U6 — Bodies instead of staging — STATUS: items 1 and 3 implemented and tested (kernel + simulator UI tests), Outliner moves to U2

**Done first, before U1** (2026-10-24): every later phase -- U1's body
selection, U2's Outliner, U3's two-body booleans -- builds on "N bodies", and
doing U1-U3 against tip + staged would have meant writing them twice.

The biggest structural change: the document goes from "one tip + staged
bodies" to N first-class bodies.

1. [x] `Document` models several live bodies: every live body is a root, a
   body's identity is its *base* node (first node of its primary chain, so
   appending a fillet or move doesn't change it), and three new side tables
   carry `bodyInfo` (name, hidden, keyed by base), `stepOrder` and
   `sketchOrder`. Booleans are explicit (`Document.combine`). Editing goes
   through kernel operations -- `addBody`, `appendStep`, `combine`,
   `removeStep` (splices a one-input step or boolean out and rewires what
   built on it; a boolean's tool comes back as a body; a body's first step
   takes its chain), `deleteBody`, `collectGarbage` (follows
   `dependencies(of:)`, so a body another body's sketch sits on survives).
   Format version 2: version-1 files migrate on decode (tip first, then the
   staged bodies; step order rebuilt from the dependency graph). 18 kernel
   tests in `BodiesTests` (editing, rewiring, GC, migration, the new bridge
   calls). `AppModel` edits `doc` directly -- the `features` /
   `stagedBodies` / `consumedBodies` lists, `previewingStagedBodyID` and the
   tip/staged `MoveTarget` are gone.
2. [ ] **Outliner** -- built in U2 with the sidebar. This commit's stopgap:
   the Features tab lists bodies with their steps, hide/show and delete.
3. [x] Fillet/Chamfer/Move/Measure/sketch-on-face work on any body. Fillet
   can take several tapped edges (new `EdgeFilter.nearPoints`); Move and a
   measurement edit append to (or update) any body's trailing translation;
   a join/cut from a face sketch targets the body owning the face, from a
   datum-plane sketch the active body or else the most recently edited.
   Export writes every visible body (a compound, new `k_make_compound`) --
   before, staged bodies were silently left out of the file.

**Still genuinely open:**

- [ ] "Active body" (the body last tapped) stands in for a real body
  selection until U1.
- [ ] The cutter of a Join/Cut is named "Join"/"Cut" -- if the boolean is
  removed it comes back under that name, not a "Body N".
- [ ] Removing a body's first step deletes its whole chain; a sketch on one
  of those faces then fails to evaluate (reported per step), it isn't
  re-seated.

## Phase U7 — History sidebar — STATUS: implemented, kernel- and simulator-UI-tested, on-device confirmation pending

1. [x] Linear timeline (since U2); **tapping a step reopens it with its
   settings** in the tool panel -- box/cylinder sizes, revolve angle (plus
   Edit Sketch), fillet radius / chamfer distance (switchable), boolean op,
   a move's X/Y/Z, a push/pull distance; an extrusion opens its editor and
   arrow (Phase 6e). An edit replaces the step in place, one undo step;
   later steps rebuild through the memoised evaluator. Sketch-based steps
   keep their pencil to reopen the sketch; every step can be removed
   (`Document.removeStep` rewires what built on it).
2. [x] Direct edits (push/pull, Move) land as ordinary steps -- one undo
   stack, one history (they always did since U5/U6; listed and editable here).
3. [x] ⚠ **Relevance filter prototype:** "Only the selection's steps" in
   History; with a body selected (whole or by a face/edge) only the steps
   that build it show -- its chain, bodies it absorbed, bodies its sketches
   sit on (`Document.steps(relevantTo:)`, tested) -- and the rest fold into
   "Other steps (n)". Off by default; Adam to judge.

**Found while testing -- a crash, present since U2:** the app crashed
(EXC_BAD_ACCESS in `BRepBndLib::Add`) when the main thread asked a shape for
its bounds while a background thread was tessellating it -- meshing writes
triangulation into the shape, and bounds read it. Two crash reports in the
full UI run. Fixed at the root: tessellation now meshes a deep copy
(`k_copy_shape`; face/edge order preserved, tested), bounds come from exact
geometry only, and each body's bounds are cached once per evaluation instead
of recomputed on every view update.

**Still genuinely open:**

- [ ] Nothing confirmed on device.
- [ ] No rollback marker (editing "as of" an earlier step), no reordering.
- [ ] A step whose edit makes a later one fail shows the failure on that
  later step (as before), with no undo prompt.

## UI doc remainder — Phases U8–U11 — STATUS: implemented, on-device confirmation pending (2026-10-25)

What's still missing from the UI design doc after U1–U7, measured against its
SS12 must-have checklist and the rest of the doc. Same rules as U1–U7: pure
logic in `CadKernel` with tests, UI tests where gestures allow, each phase
committed on its own. Ordered by value for Adam's daily use; U8 first.

## Phase U8 — Handles for every number, rotate and copy — STATUS: implemented, kernel- and simulator-UI-tested, on-device confirmation pending

Finishes doc SS7 ("on-canvas handles for every numeric setting, with the
readout next to the pointer"; gizmo with rotation rings; copy mode).

1. [x] **Fillet/Chamfer radius handle:** a glyph on the first selected edge,
   pointing square to it, away from the body's middle (on the body's top
   corner when filleting every edge). Dragging it, or typing in its readout
   or the panel, makes the fillet step live and then updates *that* step --
   one step per Fillet session; tapping more edges re-rounds the new set,
   picking another body ends the session. Picking edges first now sets "Tap
   to select" on its own. A fillet/chamfer step open in History has the
   same glyph.
2. [x] **Handles for primitives and planes:** the Box/Cylinder tool shows its
   body before Add -- a live preview in the document, kept out of the undo
   history (`reevaluate` commits around it, autosave skips it) -- with W/D/H
   or radius/height arrows; Add keeps it, Cancel (or ending the tool any
   other way, or undo) drops it. A box/cylinder step open in History gets
   the same arrows, placed where the body is now (after any Move). The Plane
   tool draws its plane-to-be with an offset arrow. One generic
   `DragHandleKind`/`DragHandleGeometry`, several glyphs at once.
3. [x] **Rotate:** three rings on the Move gizmo about a **movable pivot**
   (default the body's middle; "Pick Pivot" then tap a face or edge;
   "Centre Pivot"), each with a knob to drag round it, 15° steps. Typed
   angles in the panel (Rotate X/Y/Z, applied X then Y then Z about the
   world axes). Kernel: `Matrix4` products, rotations, rigid inverse, Euler
   angles, `Matrix4.move(pivot:offset:rotation:)`; `Document.setMove` --
   the trailing Move is one rigid matrix, updated in place, rebasing the
   measurements and face sketches recorded on that node; `MeasurementResolver`
   composes matrices, so a measurement follows a turned body, normals
   included. The pivot is UI state only (in the body's own coordinates): the
   document stores just the matrix, and X/Y/Z reads "how far the pivot
   travelled". History shows "Move" or "Move and turn", with X/Y/Z and
   angles editable there too.
4. [x] **Copy mode:** Move / Copy in the Move panel -- the first move or turn
   duplicates the body (`Document.duplicateBody`: its whole tree with fresh
   ids, the sketches it builds from copied and re-seated on the copy) and
   moves the copy, which becomes the selection; further moves in the session
   move the same copy, "New Copy" starts another.
5. [x] **Snapping while dragging Move arrows:** the body's near side, middle
   or far side lines up with other bodies' vertices and edge midpoints (and
   the origin) within 10pt on screen, with a dotted magenta guide line to
   what it snapped to; else its near side snaps to 10 mm grid steps.
   ⚠ Hold-off prototype: dragging slower than 40 pt/s turns snapping (and
   the rings' 15° steps) off. The snap rule is `CadKernel.MoveSnap` (6 tests).

**Found while testing:** on the phone the rings are larger than the screen
close up, so two of the three knobs sat off-screen; each knob now takes
whichever side of its ring is in view.

**Still genuinely open:**

- [ ] Nothing confirmed on device -- especially the hold-off speed (40 pt/s
  is a guess) and the ring knobs' feel.
- [ ] The pivot can't be dragged on the canvas, only picked or typed.
- [ ] Only Move arrows snap; extrude/push-pull/size glyphs don't.
- [ ] A fillet glyph with every edge selected sits on the bounding box's
  corner, which after a turn isn't on the body.
- [ ] Editing a Move step's X/Y/Z or angles from History doesn't rebase
  measurements picked on it (the Move tool's edits do).

## Phase U9 — More sketch tools — STATUS: implemented, kernel- and simulator-UI-tested, on-device confirmation pending

Doc SS5's tool list; before this only Line, Rect, Circle.

1. [x] **Arc**, three-point (a stroke for the ends, then a touch for the
   point it passes through) and centre-start-end (a stroke from the centre
   to the start, then a touch for the end); ends that snapped onto points
   are joined to them. The chord shows between the two touches. Arc hits
   now respect the arc's span (they were tested as full circles), so arcs
   select, trim and tangency work on them. `SketchGeometry` (arcs, circle
   through three points).
2. [x] **Trim** (a pen: armed, each tap cuts the piece of a line, circle or
   arc between its crossings; the piece that's left keeps the id and its
   direction constraints, a middle cut makes two, a circle becomes an arc)
   and **Offset** (Smart menu / rail: a selected region, a circle, or lines
   and arcs joined end to end; outward for closed shapes, left of travel for
   open ones; the new copy is selected and its distance stays editable while
   it is). New ends are held on the curve that cut them by a new
   `pointOnEntity` constraint. `SketchTrim`, `SketchGeometry.offset`
   (neighbours re-joined at the crossing nearest the old corner, tangent
   joints left alone, collapse detected).
3. [x] **Polygon** (3-24 sides, to a corner or to the middle of a side): side
   lines plus construction spokes to the centre, all spokes equal and all
   sides equal -- stays regular while sized or turned. **Point**: tap to
   place; placed points survive deleting entities (`removeEntities` only
   orphans the removed entities' own points) and draw as small crosses.
4. [x] **Project**: the edges of the body a face sketch sits on (all visible
   bodies under a plane sketch) flattened onto the sketch as construction
   geometry with fixed points -- lines, and circles/arcs recognised as such,
   edges seen end-on dropped, coincident repeats merged
   (`SketchProjection`). New `fixed` constraint (planegcs coordinate
   constraints).
5. [x] **Construction lines**: `Sketch.construction`, drawn dashed, never
   part of a region, no length label unless one drives them; the
   "Construction" tool toggles the selection.
6. [x] ⚠ **Typing a length mid-stroke**: digit keys on a hardware keyboard
   while a line (or circle) is being drawn fix its length (radius), shown in
   the panel, committed as a driving dimension. Prototype -- needs an iPad
   with a keyboard; no UI test (XCUITest can't type while a touch is down).
7. [x] **Constraints panel**: a Constraints page in the sidebar while
   sketching -- every constraint listed with its glyph; tap to select it on
   the canvas, turn it off (`Sketch.suppressed`, left out of the solve) or
   delete it.
   (Ellipse and spline stay in the backlog: the solver bridge has neither.)

**Found while testing:** a hexagon's ten equal-length constraints drew
twenty "=" glyphs over the shape, and a tap inside it to select the region
hit one. Equal chains now mark each entity once, construction geometry
carries no glyphs, and line glyphs sit on the side away from the drawing's
middle (they were always on the left of the line -- inside an anticlockwise
shape). Also: the sketch rail flyout grew to 11 rows, taller than a
landscape phone, so long flyouts lay out in two columns.

**Still genuinely open:**

- [ ] Nothing confirmed on device; typed lengths never tried with a keyboard.
- [ ] Trim doesn't extend; a trimmed line's length dimension is dropped.
- [ ] Offset of an open chain whose pieces cross after offsetting isn't
  cleaned up (self-intersections are left).
- [ ] Projected geometry is a snapshot: it doesn't follow the body if it
  changes later.
- [ ] Tapping near a polygon's centre picks a construction spoke before
  the region.

## Phase U10 — Reach every tool: command search, hotkeys, selection filters — STATUS: implemented, kernel- and simulator-UI-tested, on-device confirmation pending

Doc SS4/SS12: every tool reachable four ways; before this two.

1. [x] **Command search:** a magnifier on the top bar (and X, Cmd-K) opens a
   field over the canvas listing every tool for where the user is (model
   or sketch), ranked prefix > word > contains > letters-in-order
   (`CommandSearch`), each with its key; tools the selection doesn't fit
   are ghosted. Return runs the first that can run; Close or a tap outside
   dismisses it.
2. [x] **Hotkeys:** one key per tool from `ToolHotkeys` (model: B box, Y
   cylinder, P plane, S sketch, Q push/pull, F fillet, H chamfer, U union, M
   move, I measure; sketch: L line, R rect, C circle, A arc, G polygon, O
   point, T trim, E extrude, D dimension, K construction, P project), the
   same key again puts a modal tool down; Delete deletes the selection (or
   a typed digit mid-stroke); Esc drops a half-drawn arc, puts the pen
   down, ends the tool or closes the open step, then clears the selection.
   The numpad takes typed digits, operators, brackets, Delete, Return (set)
   and Esc while it's open (the app's own shortcuts stand aside then, and
   while search is open). Remapping stays later.
3. [x] **Selection filters:** a filter button with the view controls opens
   Faces / Edges / Bodies toggles (persisted; one always stays on). Bodies
   only: a tap on a face or edge picks its body. Edges without faces: a tap
   on a face picks the nearest edge within ~12pt, read from the pick
   buffer (`Renderer.pickEdge(near:)`). A hit the filter turns away does
   nothing (it isn't an empty-canvas tap). `SelectionFilter`.
4. [x] ⚠ **Box select:** a Pencil drag on empty canvas (no pen armed), or a
   finger held still for 0.45 s then dragged, draws a dashed rectangle;
   what's wholly inside becomes the selection -- bodies by their bounding
   boxes (edges along their length when only edges are allowed), and in a
   sketch its lines, circles, arcs and placed points. Orbit stands down
   while a box drag is live. `IntentMapper`: `.boxSelect` intent, new
   `.longPressDrag` gesture; `BoxSelect`.
5. [ ] **Pen hover highlight** on a Pencil-hover iPad: still in code since
   Phase 3, still never seen -- needs the device.

**Found while testing:** XCUITest on iOS can type plain letters into the
app (B opens Box), but its synthesized **Esc never arrived** -- neither the
app-wide Esc shortcut nor the search field's own `onKeyPress(.escape)`
fired, on the iPhone or iPad simulator -- and Cmd-K arrived in one run out
of several. Moving Esc to a UIKit key command on a first-responder canvas
didn't change that and risked taking keys from text fields, so it was
backed out. Both use SwiftUI's standard shortcut API; whether they work
with a real keyboard is an on-device check.

**Still genuinely open:**

- [ ] Nothing confirmed on device; Esc and Cmd-K unverified (above).
- [ ] Hotkeys aren't remappable.
- [ ] Box select picks whole bodies or edges, never faces; it replaces the
  selection rather than adding to it.
- [ ] Pen hover (item 5).

## Phase U11 — Modify tools and organisation — STATUS: implemented, kernel- and simulator-UI-tested, on-device confirmation pending

1. [x] **Mirror** -- `Operation.mirror(node, origin, normal, keepOriginal)`:
   reflect a body in YZ / XZ / XY (through the origin) or a tapped flat
   face or plane (drawn while the tool is open), joining both halves or
   keeping only the reflection. `Matrix4.mirror`; the reflection goes
   through OCCT the right way out (measured: volume positive, faces
   intact). In a sketch, **Mirror** copies the selected lines, circles and
   arcs about the last selected line (`Sketch.mirrorEntities` /
   `copyEntities`, arcs re-oriented). **Pattern** --
   `Operation.pattern(node, PatternSpec)`: linear (count, spacing, X/Y/Z) or
   circular (count over an angle about a world axis through the origin; a
   full turn spaces evenly, a partial one includes both ends), every copy
   unioned in. One step per tool session that follows every setting, and a
   spacing arrow (U8's glyphs). 13 kernel tests (`ModifyToolsTests`).
2. [x] ⚠ **Shell** -- the spike held up for prismatic and revolved bodies
   and is shipped with its limits stated: `Operation.shell(node,
   openFaces, thickness)`, walls grow inward, open faces re-found by point
   and normal. **Negative results** (`ShellSpikeTests`, 8 tests):
   - a box or cylinder open at the top hollows to the exact volume;
   - a *closed* shell came back as the cavity alone (volume 2592 for a
     20x20x10 box, not 1408) -- refused;
   - a *filleted* box can't be hollowed by any MakeThickSolid mode tried --
     intersection joins return it unhollowed, arc joins return an invalid
     solid, and ShapeFix "repairs" pass validity with ~1 mm tolerances and
     poke outside the body. All refused with a clear message; the bridge
     checks validity, that material was actually removed, that the result
     stays inside the body, and tolerance <= 0.01 mm. **Shell then fillet**
     works (tested) -- the panel says so.
   - walls meeting in the middle (2x thickness >= the body's smallest
     extent) are refused up front.
3. [x] **Offset Face** for any face, flat or curved:
   `Operation.offsetFace(node, point, normal?, distance)` -- the solid
   between the face and its offset (`BRepOffset_MakeSimpleOffset` with its
   solid flag; flat faces came back inside out and are turned round)
   unioned or cut. A hole's wall offset into the material makes the hole
   bigger by exactly that (tested). An arrow along the face's real normal
   at the picked point (new `k_face_normal_at`), typed distance, one step
   per session. **Replace Face is not built** (below).
4. [x] **Outliner folders**: `Document.folders` / `folderOrder` /
   `bodyFolder` (by base, so steps don't move a body out); Group (Smart
   menu, More) puts the selected bodies in a new folder; folders show,
   hide (hiding every body in them), rename, delete (bodies stay); a body's
   menu moves it between folders; a copy lands in its original's folder;
   deleted bodies leave. Older files decode with none.
5. [x] **Section view** (view controls): cuts square to X/Y/Z through the
   model's middle, flip side, offset by an arrow on the plane; a clip plane
   in the face and edge shaders, back faces drawn flat in a section colour
   so the cut reads as solid; picking goes through the cut. **Saved
   views** (Outliner > Views): camera (target, angles, distance, ortho)
   plus section state, stored in the document (`SavedView`), restored with
   the camera animation; rename, delete.

**Found while testing:** UI tests tapping `buttons["Mirror"].firstMatch`
hit the Smart menu's Mirror (which puts the tool down) rather than the
panel's action; the panel buttons have their own identifiers now. The full
suite then caught two regressions of this phase: (1) widening the view
controls for the filter and section buttons squeezed the iPhone tool sheet
(its Extrude button scrolled out of reach) and pushed the centred Smart menu
under the sidebar -- those two buttons now sit in their own capsule above
the view controls, which kept their width; (2) with Offset Face and Shell
also taking a face, Select Body fell out of a face's top five Smart-menu
tools into More -- it ranks above Plane now (priority 40).

**Still genuinely open:**

- [ ] Nothing confirmed on device.
- [ ] Replace Face (move a face onto another surface) isn't built; Offset
  Face covers moving one along its own normal.
- [ ] Shell can't follow a fillet (OCCT); circular patterns only turn about
  world axes through the origin; mirror planes from faces are fixed where
  the face was when picked.
- [ ] The section has no "Section only" mode and no silhouette lines on the
  cut; caps are back faces, not true capping geometry (a thin wall seen
  edge-on shows through).
- [ ] Folders hold bodies only (not sketches or planes), one level deep.

**Still out of scope** (unchanged): Visualization and Drawings workspaces,
AR, desktop mouse/trackpad presets and menu bar, Sweep/Loft, more
import/export formats.

## Phase D — On-device pass for U1-U12 — STATUS: next (the U11 build is on the iPhone 14 Pro; U12 needs installing)

Every U-phase closed as "on-device confirmation pending". This is that
pass, gathered in one place. Two devices, because they exercise different
paths (Testing strategy below): the **iPhone 14 Pro** (finger only, bottom
sheet) and the **iPad Pro 12.9" (6th gen) with a Pencil** (Touch + Pen,
floating panel, Pencil hover, ideally a hardware keyboard). Results go in
CHANGELOG as pass / fail / feel notes; failures become U12 items.

**iPhone (finger only):**
- [ ] U1-U3: tap selects and toggles, empty tap clears, Smart menu fits and
  its More menu works, numpad and arithmetic, Move starting by itself on a
  body isn't too eager (U3's open question).
- [ ] U4-U5: double-tap a face to sketch on it; Line armed; drag glyphs --
  placement off the face with big faces close up; join/cut by dragging.
- [ ] U7: History edits, the relevance filter (keep it or drop it?).
- [ ] U8: box/cylinder preview arrows; fillet glyph; **rotation knobs** (do
  they reach and feel right?); **snapping speed** -- is 40 pt/s the right
  hold-off?; Copy mode.
- [ ] U9: arc's two-touch flow; polygon; trim taps; offset; project on a
  face sketch; construction toggle; Constraints page.
- [ ] U10: command search; filters; **finger box select** (hold 0.45 s then
  drag -- does it fight orbit?).
- [ ] U11: mirror, pattern, shell (and its refusal on a filleted body --
  acceptable?), offset a hole's wall, folders, section view legibility,
  saved views.
- [ ] U12: Replace Face onto a plane, another body's face, a cylinder;
  **glyph snapping** (does flush-with-a-vertex catch when wanted and let go
  when not? are round-number steps right at each zoom?); the **pivot
  knob** (reachable next to the arrows and knobs? snaps where expected?);
  Extend; box select adding; section caps and outlines (legible? smooth to
  drag on a bigger part?), Section only; a pattern about a picked edge;
  nested folders; a live projection following a resized body.
- [ ] General: frame rate with several bodies, anything that crashes.

**iPad + Pencil (+ keyboard if available):**
- [ ] Touch + Pen preset switching on the first Pencil touch; Pencil draws,
  fingers navigate.
- [ ] **Pencil hover highlight** (U10 item 5 -- in code since Phase 3, never
  seen).
- [ ] **Pencil box select** on empty canvas.
- [ ] Floating tool panel placement next to the work.
- [ ] Keyboard: tool letters, **Esc** and **Cmd-K** (unverifiable in the
  simulator, U10), Delete, typing digits into the numpad, **typing a length
  mid-stroke** (U9 ⚠), a **remapped key** (U12).

## Phase U12 — Follow-ups from U8-U11 — STATUS: items 3-11 implemented, kernel- and simulator-UI-tested, on-device confirmation pending; items 1-2 wait on Phase D

Built before Phase D had been run, so the two items that depend on it are
still open. Everything else from the list is in.

1. [ ] **Whatever Phase D finds** -- Phase D hasn't been run yet.
2. [ ] **Esc / Cmd-K on a real keyboard** -- still only to be fixed if they
   fail there (the `UIKeyCommand`-on-the-hosting-controller route below
   stands).
3. [x] **Replace Face** -- `Operation.replaceFace(node, point, normal,
   target: GeometryRef)`: a flat face moved onto another face (flat or
   curved, on any body, its surface extended) or a plane. New
   `k_replace_face_tools`: the face swept both ways along its normal, the
   sweeps split by the target (`BRepAlgoAPI_Splitter`), the pieces between
   the face and the target kept -- outward ones joined, inward ones cut --
   through the usual boolean ladder. Parallel up/down, tilted (adds and
   cuts at once) and onto a cylinder's surface all come out to the exact
   volume (7 kernel tests); a target square to the face, or one the sweep
   never meets, is refused. Tool on the Modify rail, hotkey R, offered by
   the Smart menu for two faces or a face and a plane; first face moves,
   Swap reverses. It **follows the target**: resize the other body and the
   face goes with it.
   Underneath, a new shared piece: **`GeometryRef`** (face / edge / datum,
   re-found by point and normal each evaluation, like `FaceRef`). Its node
   is a *reference*, not an input -- in `Document.dependencies` and the
   hash, not in `referencedNodeIDs` -- so a target on another body doesn't
   pull that body into this one. Splicing a step out, duplicating a body
   and an in-place Move all carry references along (`replaceMove`,
   `rebaseGeometryRefs`).
4. [x] **Snapping for every glyph** -- `GlyphSnap`: extrude, push/pull,
   offset face, box sizes, cylinder height, plane and section offsets and
   pattern spacing snap flush with any drawn vertex or edge middle along
   their arrow (their own body's included), else to a round number whose
   step follows the zoom (0.1 ... 100 mm, at least ~18 pt apart); radii snap
   to round numbers only. Same 40 pt/s hold-off and dotted guide as Move's
   arrows; typed values never snap. The **pivot is a knob** on the canvas:
   drag it in the plane facing you; within 14 pt of a vertex, an edge's
   middle or the body's centre it snaps there (Pick Pivot still works).
5. [x] **Sketch follow-ups.** **Extend** (sketch rail, hotkey W): tap near a
   line's or arc's end and it grows to the next curve, the new end held on
   that curve; an end shared with another entity isn't moved (it would drag
   its neighbour). Trim and Extend **keep a line's length dimension** when
   only one end moved, re-valued to the new length (also item 11's third
   bullet). **Offset loops**: an open chain that crosses itself after
   offsetting has each loop cut out at the crossing
   (`SketchGeometry.removingLoops`). **Live projection**: projected geometry
   stays linked to its body (`Sketch.projections`); the evaluator and the
   sketch editor both re-project from the body as it is now, moving the
   fixed points in place (so constraints on them hold) or rebuilding them
   when the body gained or lost edges. A body built from the very sketch is
   projected as a snapshot -- linking it would be a cycle. **Polygon
   middle**: inside a shape, construction geometry needs a tap within 5 pt
   to win over the shape.
6. [x] **Box select** adds to the selection (a box over empty canvas clears
   nothing; a tap still does). With the bodies filter off it picks faces
   (by their mesh) as well as edges; with it on (the default) it still
   picks bodies.
7. [x] **Section view**: real cut faces (`k_section_faces`, the solid
   intersected with a large planar face), computed off the main thread per
   drawn body on every section or model change, latest request winning;
   drawn on the plane in the section colour with their **outlines** as dark
   lines. Back faces are culled again, so a hollow part shows its own inner
   walls through the cut instead of a misleading solid colour, and a thin
   wall seen edge-on no longer shows through. **Section only** hides the
   bodies (saved with views; old files decode without it).
8. [x] **Pattern / mirror references**: a circular pattern turns about a
   picked straight or round edge, a round face's axis, or a plane's normal
   (tap it while the tool is open, or the plane's Outliner row); the axis
   is drawn dashed. A mirror plane picked from a face or plane is a
   reference too. Both follow what they were picked from (kernel-tested:
   move the plane or resize the body, the copies follow). New
   `k_edge_axis`, `k_face_axis`. U11 documents decode unchanged.
9. [x] **Folders** nest, and hold sketches and construction planes as well
   as bodies (`folderParent`, `sketchFolder`, `planeFolder`). The Outliner
   draws the tree; New Folder at the top or inside a folder; Move to Folder
   on bodies, sketches, planes and folders (never into itself); a hidden
   folder hides everything under it, planes included; deleting a folder
   lifts its contents into its parent.
10. [x] **Hotkey remapping** -- `HotkeyMap` (changes over the defaults,
    stored in UserDefaults): app menu > Keyboard Shortcuts..., tap a tool,
    type a letter; a letter another tool had swaps with it; X stays search;
    Reset All. Search results and the live key list follow it.
11. [x] **Small ones**: editing a Move step in History rebases measurements,
    face sketches and references on it, as the Move tool's edits do; the
    all-edges fillet glyph sits on the body's real vertex nearest its
    bounding box's corner; a trimmed line's length dimension is kept (5).

**Found while testing:** the hotkey test couldn't open the app menu -- once
a SwiftUI `Menu` is open the app never reports idle to XCUITest (every step
then waits out a 60 s timeout), the same thing `-inputPreset` was added for
in U1. The editor opens from a `-openHotkeyEditor` launch argument in the
test. A container-level accessibility identifier on the editor sheet
overrode its rows' identifiers (SwiftUI propagates it); removed.

**Tests:** kernel 318 (39 new: `ReplaceFaceTests`, `GeometryRefTests`,
`SectionFacesTests`, `SketchFollowUpTests`, `U12SmallPiecesTests`). UI:
`U12UITests` (9). Full UI suite: 58/58 passing (about 20 minutes).

**Still genuinely open:**

- [ ] Nothing confirmed on device -- items 1 and 2 above depend on that.
- [ ] Glyph snapping, the pivot knob's feel and the section caps'
  legibility are simulator-checked only (the snap thresholds are guesses).
- [ ] Replace Face moves flat faces only; the target can be curved.
- [ ] A live projection matches curves to their old selves by kind and
  nearness; a body whose edges reorder *and* move a lot can attach a
  constraint to a different edge. Projections of bodies built from the
  sketch stay snapshots.
- [ ] Extend won't move an end shared with another entity (Fusion splits
  it; here it refuses with a message).
- [ ] Section caps recompute per drag step for every body (fine for small
  parts; a heavy model may lag). Section-only caps aren't pickable.
- [ ] Folders can't be reordered by drag; no drag-and-drop in the Outliner.

## Phase U13 — Simplify, and make it fast — STATUS: implemented, kernel- and simulator-UI-tested, on-device confirmation pending

Adam (2026-11-25): "it feels so complex to use." A review of the panels, the
3D view and the grids found 19 things that made the app harder than it
needed to be, plus several performance problems found while fixing them.
All are fixed here. Several go against parts of the UI design doc; they're
listed as deviations 3-6 below, and the doc should be updated to match.

**Decided deviations from the UI doc (U13):**

3. **Nothing starts on its own.** Doc SS4 has a selection's default tool
   start by itself ("selecting a body turns on Move straight away"). In use,
   every selection put a manipulator (three arrows, three rings, a pivot)
   or a push/pull arrow on the model, and those sat on the faces the next
   tap was for. Selecting now only selects; the Smart menu offers the tools.
4. **Double-tap only looks.** Doc SS2/SS5 has a finger double-tap on a flat
   face look at it *and open a sketch*. People double-tap to look; the
   sketch they didn't want then needed a Cancel (with a confirm). Now a
   double-tap looks square on at a flat face or plane, frames the body for
   anything else, and looks straight down at the ground grid.
5. **A tap replaces the selection.** Doc SS4's tap toggled items in and out,
   so a second face added to the first (and ended the auto-started
   Push/Pull). A plain tap now replaces; tapping what's already selected
   keeps it (so a double-tap's two taps don't cancel out). **Select Multiple**
   (view options) makes taps add and remove. Tools that collect several
   picks -- Shell, Fillet, Measure, Replace Face -- always add. Box select
   still adds; Outliner rows still toggle. The sketch's own taps are
   unchanged (they accumulate: constraints need two lines).
6. **The rail is Sketch, Create and Measure.** Doc SS3/SS6's four flyouts
   (Sketch, Create, Modify, Arrange) put every tool one tap deep, mostly
   greyed out. Modify and Arrange tools all act on a selection, so the
   Smart menu, command search and hotkeys reach them. In a sketch the rail
   is a flat strip of the sketch tools (no flyout).

### Panels

1. [x] **One way to finish, one way to back out.** Every tool panel, the
   extrusion editor and a History step's settings have ✕ and ✓ in the same
   place (`AppModel.confirmPanel` / `cancelPanel`). ✓ keeps what the panel
   shows (it adds the Box, Cylinder or Plane, and applies a Fillet, Shell,
   Pattern or Replace Face not yet applied); ✕ puts the document back to
   `panelStartDoc`, captured when the panel opened -- one undo step, so undo
   brings the work back. An undo mid-tool moves `panelStartDoc` to the
   undone state, so ✕ never redoes. Return is ✓ and Esc is ✕ on a keyboard.
   Replaced: Done; Cancel + Add Box / Add Cylinder; Add Plane; Apply then
   live; one-shot Mirror and Replace buttons.
2. [x] **Live where it can be.** Mirror (new `mirrorSessionNode`), Pattern
   (from the moment there's a body) and Shell (from the first face; each
   further face tapped opens too) preview live. Shell only accepts a tapped
   face that lies on an outer face of the body as it was -- the new inner
   walls aren't faces OCCT could open. Replace Face applies on ✓: a live
   preview would move the face its plan is picked from. Fillet applies on
   its first drag, typed value or ✓, as in U8 (filleting every edge of a
   body the moment the tool opens would be slow and often fail).
3. [x] **Merged tools.** Push/Pull takes any face: a flat one pushes or
   pulls, a curved one is offset (the Offset Face tool is gone; the
   operation stays). **Combine** replaces Union / Subtract / Intersect: it
   joins at once and its panel switches to Cut or Intersect in place
   (`combineSessionNodes`). **Fillet**'s panel has Fillet / Chamfer (the
   Chamfer tool is gone). **Arc** has 3 points / Centre (Centre Arc is
   gone; `arcForm` remembers the choice). Search still finds them by their
   old names (`ToolSpec.aliases`); stored usage counts and hotkey remaps
   naming a removed tool are skipped. Hotkeys: H (Chamfer) is free, U is
   Combine.
4. [x] **Extruding a sketch region:** distance and Extrude (or Revolve,
   chosen above it), with direction and Auto / New Body / Join / Cut
   folded under **More**. The fold's label names any non-default choice
   ("More: cut"), so nothing chosen is hidden.
5. [x] **Hints only for what a tool is waiting for.** Standing instructions
   ("Or drag the arrow", "Later steps rebuild from this one", the Measure
   legend, the select-mode paragraph) are gone. Shell's OCCT warning shows
   only when the body has a fillet or chamfer.
6. [x] **Settings.** Input preset and tool panel style moved from the app
   menu to a Settings sheet (`-openSettings` opens it for tests). The twist
   setting is gone (see 3D view 3).
7. [x] **Smaller ones.** Move shows X / Y / Z; its turn and pivot fold under
   Rotate, which opens itself once there's a turn. Fillet has no
   All / Tap switch: no edges tapped means every edge. A flat face or plane
   tapped while choosing where to sketch starts the sketch.

### 3D view

1. [x] Nothing starts on selection (deviation 3). `isDefault` is off for
   Move and Push/Pull; `autoStartedTool` and `autoStartDefaultTool` are gone.
2. [x] Double-tap only looks (deviation 4). `lookAtAndSketch` is now `lookAt`.
3. [x] **Pencil and twist.** The first Pencil touch still switches
   Automatic to Pencil-draws, but now says so once (`AppModel.notice`), and
   the sketch's top bar shows what draws (pencil or finger icon). A
   two-finger twist always orbits (`IntentMapper`; `IntentContext.twistOrbits`
   removed) -- it used to orbit or do nothing depending on the preset, a
   setting, and whether a pen was armed.
4. [x] Tap replaces; Select Multiple adds (deviation 5).
5. [x] **Quieter sketch labels.** A line's or circle's current size is faint
   unless it's a dimension the user set or it's selected
   (`SketchDimensionLabel.driving` / `emphasized`). Still tappable.

### Grids

1. [x] **One procedural grid** (`vertex_grid` / `fragment_grid`): the ground
   (XY) grid, with the XZ and YZ grids shown only when looked at nearly
   square on (Front / Right views). Before: three fixed 200 mm grids
   crossing at the origin, always drawn, opaque.
2. [x] **One grid while sketching:** the sketch plane's replaces the world
   grid. Before: a second grid with a different spacing on the same plane.
3. [x] **Axis colours by world axis:** a sketch's axes are red / green /
   blue by the world axis they lie along (grey if neither). Before: a Front
   sketch's "Y" was green while the same line is world Z, blue.
4. [x] **Spacing follows the zoom:** minor lines at `GlyphSnap.step` (the
   step drags snap to, 0.1 ... 100 mm, at least ~18 pt apart), majors ten
   times that; minor lines fade before they crowd; the grid fades with
   distance and at grazing angles and follows where the camera looks. The
   step shows beside the units ("mm · grid 10").
5. [x] **Snapping matches what's drawn:** Move's arrows snap to the same
   zoom-following step (was a fixed 10 mm under a 20 mm grid). Sketch
   strokes don't snap to the grid -- the grid is visual there, as before.

### Performance (found while fixing the above)

1. [x] **The whole model was re-uploaded to the GPU on every SwiftUI
   update.** `MetalView.updateUIView` called `Renderer.update(mesh:)` and
   `update(edges:)` unconditionally, and they rebuilt the vertex and index
   buffers each time. Now gated on `AppModel.meshRevision`; the sketch
   layers skip unchanged input.
2. [x] **...and SwiftUI updated every frame.** `ContentView` held the
   per-frame overlay models (label, glyph and handle positions) as
   `@StateObject`s, so each re-projection re-ran its whole body -- and with
   it item 1 -- 60 times a second whenever anything was overlaid. They're
   now held in a plain `Overlays` box; only the layer drawing each one
   observes it. Dimension labels were also published every frame even with
   the camera still; now only when they move.
3. [x] **Autosave ran on the main thread on every evaluation** -- encoding
   the whole document as pretty-printed JSON and writing it to disk on
   every frame of a drag. Now debounced (0.5 s) on a background queue, and
   flushed when the app leaves the foreground.
4. [x] **Every evaluation re-meshed every body.** Each body was copied and
   re-tessellated even when unchanged -- dragging one body's push/pull
   re-meshed all the others every frame. Meshes are now cached by the
   evaluator's `Shape` object (it returns the same one for an unchanged
   node) and deflection; only changed bodies go to the kernel.
5. [x] **Push/Pull's arrow scanned the whole mesh** for its face's outline
   every time the handles were read; cached per mesh revision and face.
6. [x] **The sketch grid's buffer was rebuilt on every SwiftUI update**;
   replaced by the procedural grid (no buffer).

### Round 2 -- from Adam on the iPhone (2026-11-25)

1. [x] **Two-finger twist turned the wrong way** -- negated in
   `handleRotation`: the model turns with the fingers.
2. [x] **The sidebar crowded the iPhone panel** ("adding a box should hide
   the menu on the right so we can see all the params"): opening a tool or
   a sketch on iPhone closes the sidebar. Not a History step's settings --
   those open *from* the sidebar.
3. [x] **Lining a sketch up with the box under it** ("how do I set a
   measurement from one side to another?"): already possible -- Project
   brings the face's edges in, then a sketch line and a projected edge,
   both selected, take a Distance. Not yet automatic (see open items).
4. [x] **Undo in a sketch took away the box** ("it removes the whole box
   and doesn't undo the last thing I did"). An open sketch is session
   state; it reaches the document -- and its undo history -- on Finish, so
   Undo skipped everything drawn and popped the step before the sketch. The
   open sketch now has its own history (`ValueHistory<Sketch>`): every
   change is a step, a touch gesture (a stroke, a drag) is one step when it
   ends, and Undo / Redo walk it -- never past the sketch as it opened.
   Out of the sketch, the document's history as before. A region extruded
   with the sketch still open is undone once the sketch is closed.
5. [x] **Text** ("make a circle and put text on top -- I don't see any
   options"). New: `SketchText` in the sketch (string, font, cap height,
   placement), real geometry. **Text** on the sketch strip places a block
   where you tap; with a circle or arc selected (the Smart menu offers it)
   it's set along that, outside or inside, following the circle when it
   changes. A tap on a letter selects the block; a drag moves it (round the
   circle for text along one); its panel edits the words, font (every font
   on the device), height and angle / side and position. Extrude, Join and
   Cut take the whole block in one step. Underneath: `TextOutline` (CoreText
   glyph outlines, flattened; faces with their holes by nesting depth),
   `SketchRegionRef.text`, and a new bridge call
   `k_make_faces_from_polygons` (faces with holes, a compound for a word).
   Old documents load unchanged.
6. [x] **Edges were hard to hit on the phone:** a tap within 8 pt of an edge
   (4 for the Pencil) picks the edge over the face beside it.

**Found while testing round 2:**

- **Push/Pull on a curved face did nothing** -- nor did U11's Offset Face.
  A curved face is remembered by its area centroid, which for a full
  cylinder's side is on the axis, inside the part: it projects nowhere on
  the surface, so there was no normal, no arrow, and (typed values go
  through the arrow) no offset at all. U11's test used a flat face. The
  arrow now stands on the face as drawn, at its mesh vertex nearest the
  camera.
- **On iPhone, More's options were out of reach**: unfolded inline they ran
  off the end of the one-row panel. They open in a popover there now.
- **Every grey hint and field label in the panels was invisible.** Text
  styled `.secondary` drawn straight onto the frosted chrome came out
  unseen -- laid out (the UI tests, reading the accessibility tree, found
  it every time) but not drawn. Found by screenshot: a panel holding only a
  hint looked empty. A shared `.muted` style (primary at 65%) replaces it
  across the views. Likely why some panels felt like they gave no guidance.
  Also, a new panel subject now starts scrolled to its beginning on iPhone
  (a precaution added while chasing this; not the cause).
- **The debounced autosave crashed the app at launch**: a `DispatchWorkItem`
  closure formed in a `@MainActor` method is main-actor isolated and traps
  on the autosave queue. Built in a `nonisolated` function now.

### Round 3 -- from Adam on the iPhone (2026-11-26)

1. [x] **"No way to change a text extrusion's amount (maybe it's just slow?)"**
   Both. A sketch closes itself once all its shapes are extruded, and that
   is what puts the new extrusion's distance editor and arrow up -- but the
   check counted only lines and circles, so a sketch of text never closed
   and the editor never showed. Texts count now. And it was slow: each
   letter was hundreds of short lines (eight per curve), so every boolean on
   a word worked through thousands of edges. Letters are now the font's own
   lines and Bézier curves, built exactly (`TextOutline.Segment`, new bridge
   call `k_make_faces_from_curves` replacing the polygon one) -- an "O" is
   32 curves, not ~256 lines.
2. [x] **"How can I rotate the text?"** The Angle field was last in a long
   iPhone row, out of sight. It comes right after the words now, with ↺ / ↻
   15° buttons.
3. [x] **"The number entry has too much in it -- I can barely see Set ...
   units should be a global setting."** The pad is digits, a point, a minus
   (flips the sign) and delete, with a tall Set -- no calculator, no unit
   keys; 228 × ~240 pt, fits a landscape phone. **Units** (Settings:
   millimetres or inches, `LengthUnit`): every field, dimension label,
   readout, measurement, History line and the grid show and take lengths in
   it; snapping and the grid use round steps of it (1/32 ... 12 in). The
   document stays in millimetres.
4. [x] **"If I extrude text, then move it, the extrusion doesn't follow."**
   An open sketch's edits only reached the document on Finish. Now a sketch
   that already feeds extrusions passes each finished edit on to them as it's
   made (into `doc`, no undo step; Finish records it; Cancel puts the
   committed sketch back).
5. [x] **"Text 10 mm from a top edge of a box -- how?"** Straight text now
   hangs off a sketch point (`SketchText.Placement.atPoint`; round 2's fixed
   position loads as a new point there). A sketch on a face brings the
   face's body's edges in as references by itself (what Project did). Select
   the text and an edge (or any line) and the panel gives the Distance --
   type 10. Also a point and a line. The anchor isn't grabbable or marked
   on its own: a tap there is a tap on the text.
   Projected references don't count as drawn (Cancel doesn't ask) and
   carry no dimension labels.
6. [x] **"Click and hold a tool: what it does, how to use it (a picture?)"**
   A long press on any rail, sketch-strip, Create or Smart menu button shows
   a card: the tool's icon (with a bounce), name, key, what it does and
   numbered steps (`ToolHelp`, a switch over every tool so none can ship
   without). The press doesn't start the tool. Not animated demos -- see
   open items.
7. [x] **"The right side UI can be pushed to the right more."** iOS keeps
   the notch's margin on both sides of a landscape iPhone. On the side
   without it the chrome now comes out to the edge -- the corner clusters
   22 pt in, clear of the rounded corners -- and follows rotation.
8. [x] **"A cylinder doesn't look totally round -- I can see sides."** The
   shape is exact; its display mesh wasn't, twice over: meshing limited only
   how far a facet strays (a 5 mm cylinder at 150 mm got ~11 sides), and
   shading was flat per triangle. Meshing now also limits how far a facet
   turns (0.08 rad, ~80 round a circle; edges and STL too), and the mesh
   carries the surface's normals for smooth shading.

### Round 4 -- centring (2026-11-26)

Adam: "I made a cylinder, sketched a rectangle on top, and want it centred
on the middle of the cylinder -- I can't find which button does that."
There wasn't one; it took two point-to-line distances and arithmetic.

1. [x] **Centre** (Smart menu, for a shape and a circle, a shape and a
   point, or a line and either): the shape's middle goes on the circle's
   centre and stays there through resizing. A real constraint --
   `SketchConstraint.symmetric(a, b, about:)` (planegcs's
   `addConstraintP2PSymmetric` about a point; bridge
   `k_sketch_add_constraint_symmetric`) -- with a ⌖ glyph and a
   "Centred" row in Constraints. `SketchCentring` picks what to hold: a
   rectangle's (or any even-sided shape's) diagonal corners, a line's ends,
   a circle's centre (coincident), text's anchor. On a face sketch the
   part's own edge -- the cylinder's top circle -- is already there.
2. [x] **Centre marks**: a small + at every circle's and arc's centre,
   references included -- something to see and tap.
3. [x] **Rectangle from its centre**: Corner / Centre in the Rectangle
   panel. From the centre, the drag is half the rectangle; started on a
   circle's centre it snaps there and is held centred on it.

**Found while testing:** a shape inside another (a rectangle inside a
circle) is two regions, and the first region containing a tap was taken --
so selecting, highlighting or **extruding the inner shape could take the
outer one**, and a sketch could close as if a region were used when only
the one inside it was. The smallest containing region wins now
(`SketchProfileBuilder.region(containing:in:)`), in the kernel and the app.

### Round 5 -- a hole through (2026-11-26)

Adam: "a cylinder, a rectangle centred on top, text above it -- I want to
cut the rectangle as a hole through the cylinder. I tried Cut and it
doesn't seem to work." Reproduced in the kernel: Cut *did* cut, but only
as deep as Distance (10 mm by default) -- a pocket, not a hole -- and
nothing could say "all the way". The unextruded text kept the sketch
open, its outline drawn over the pocket, so it looked like nothing had
happened.

1. [x] **Cut Through** (extrude panel, on a face sketch): one tap cuts the
   selected shape right through the body under the sketch. A one-off --
   the next extrude is as it was.
2. [x] **`ExtrudeDirection.through`** in the kernel: the depth is worked
   out at evaluation from the face's body (its far side plus 1 mm), so the
   hole stays through when the body gets thicker. The stored distance is
   ignored; on a plane sketch it falls back to `.negative`. Also a
   **Through** choice under More and in a selected extrusion's panel (no
   Distance field, no arrow -- there's no depth to set).

**Found while testing:** opening a sketch on a cylinder's top leaves the
camera where it was -- from the default view the face is nearly edge-on
and hard to draw on (Views > Top fixes it). Not changed yet: worth
turning the view to the face on open (open question for Adam).

**Extrusions slow on the phone** (Adam, same day). Measured on the Mac
(release) with a line of text joined to a cylinder: one evaluation ~200 ms
(extrude 55, union ~140), then mesh 36 + edges 13.

- [x] **The real problem was the queue, not the kernel.** Every drag step
  (120 a second on the iPhone 14 Pro) started an evaluation; the
  evaluator actor ran them all, one after another, to the end; every
  result but the newest was dropped as superseded -- and so was every
  mesh, since its generation count changed every few ms mid-drag. The
  model stood still while the queue grew and caught up seconds after the
  finger stopped. Now one evaluation runs at a time and only the newest
  request waits; each finished result is shown; a mesh is kept if the
  shapes it meshed are still the ones displayed.
- [x] **No validity check after a rigid transform** (every extrude is
  placed by one): a rigid move can't invalidate a shape. Extrude 55 -> 33 ms.
- [x] **Booleans run in parallel** (`SetRunParallel`): build 112 -> 90 ms.
  Measured and rejected: oriented boxes (`SetUseOBB`, no gain) and a
  parallel `BRepCheck_Analyzer` (48 ms against 20 serial).
- [x] **Found doing it:** with results now landing mid-drag, the
  selection refresh moved Push/Pull's face onto the pushed face (the drag
  re-applies from the start, so it then found nothing), and dropped a face
  whose body had a step not evaluated yet. The refresh waits out a drag,
  and leaves a not-yet-evaluated body's face alone.
- Net: ~200 -> ~148 ms an evaluation, and the drag keeps up at that pace
  instead of falling seconds behind. Still open: the union is most of it
  (~90 ms in OCCT's builder for 300 letter faces against the cylinder top);
  a glue option for outward joins could cut it, but gives wrong answers
  when the text overlaps other features, so not without a guard.

**Tests:** kernel 345 (new: `CutThroughTests` -- through a cylinder, and
still through once it's 40 mm tall). UI: `CutThroughUITests`.

**Tests:** kernel 344, UI 72 -- full run green (new: `SketchCentringTests` -- a rectangle centred
keeps its size; circles, lines, odd shapes; `NestedRegionTests`). UI:
`SketchCentreUITests` (2).

**Tests (round 3, 2026-11-26):** kernel 341, all passing (new: exact
letter curves, text at a point dimensioned from a line, old fixed-position
text migrating, `LengthUnit`, inch snap steps, a round cylinder mesh with
normals, help for every tool). UI 70: the full run passed 68; the other two
were the projected references (circle radius labels; Cancel asking to
discard a sketch with nothing drawn) -- fixed, and those suites re-ran
green. That re-run was erratic (two tests ~14 min, normally ~30 s; the same
steps later in the run took 30 s) -- the Mac looked busy, but it wasn't
pinned down. Verified by screenshot: the round cylinder, the numpad, the
help card.

**Tests (round 2, 2026-11-25):** kernel 334, all passing (13 new:
`SketchTextTests` -- cap height, centring, angle, holes, pieces, along a
circle outside / inside, hit testing, an extruded O's real hole, a word in
one step, following the circle, saving, fonts -- and `ValueHistoryTests`).
UI 67: the full run passed 66, the 67th (`testDraggingThePushPullArrow`)
timed out synthesizing a tap while a device build loaded the Mac, and
passed on its own re-run. New: `SketchTextUITests` (2), undo in a sketch,
tap-near-an-edge, the sidebar closing for a tool. Verified by screenshot:
the grid, text along a circle, the panel hints now visible.

**Tests (first U13 commit, 2026-11-25):** kernel 321, all passing (3 new: merged
tools found by old names, stored remaps of removed tools skipped, twist
always orbits). UI: updated for the new flows, plus new tests for ✕ undoing
a tool's work, tap-replaces / Select Multiple, double-tap only looking, the
slim rail and one Arc tool, search by old names, and Push/Pull offsetting a
curved face. **The full UI suite has not had a clean run yet.** The first
run crashed at launch (the autosave isolation bug, fixed); the second was
still running at commit, with its failures so far all from one real bug it
found -- the iPhone panel's one row pushed Extrude out of reach once More
was opened (fixed: Extrude now comes before More). Re-run before calling
this phase done. Installed on Adam's iPhone 14 Pro for Phase D.

**Still genuinely open:**

- [ ] Nothing confirmed on device -- this changes how the app feels more
  than any phase since U2, so it goes into Phase D's checklist: tap vs
  Select Multiple, double-tap, always-on twist orbit (a pinch with a little
  turn in it may now orbit -- watch for it), the grid's fades and
  thresholds, the faint labels' contrast.
- [ ] The UI design doc (`~/work/research/cad-ui-design-doc.md`) still
  describes the behaviour deviations 3-6 replace.
- [ ] Section caps still recompute for every body on each model change
  (U12's open item; unchanged).
- [ ] ✕ after Measure removes the measurements it added, like any other
  tool's work. Consistent, but measurements are annotations, not geometry
  -- revisit if it surprises on device.
- [ ] **Sketch on a face should bring the face's edges in by itself** as
  references, so lining up with the part is: tap a side, tap an edge, type.
  Today it needs Project first.
- [ ] Text: one line only (no line breaks); text along a circle reads
  clockwise only; letters are flattened curves (8 steps a curve) -- fine
  for printing and STEP, not true splines. The font list is the device's,
  so a document opened on another device may fall back to the system font.
- [ ] The iPad's Wi-Fi link to the Mac keeps dropping (devicectl:
  "disconnected immediately after connecting"); it needs a cable.
- [ ] Tool help is text and an icon, not animated demos of each tool.
- [ ] Text is measured from its baseline's middle (its anchor) -- not
  from its top or its box. A choice of anchor could come later.

## Phase 6 — Export, Files, polish (= M6, in full)

STEP AP214 fallback writer, `UIDocumentBrowserViewController` + UTI
registration replacing the Phase 1 share-sheet-only flow, acknowledgements
screen with full OCCT/planegcs/Eigen license texts (§13 — this is a
compliance requirement, not a nice-to-have), Pencil Pro affordances (squeeze
→ contextual palette, barrel roll → plane rotation/dimension scrub, haptics
on snap, double-tap → last two tools). Pencil Pro items are additive polish
on Pencil-capable iPads only — nothing here blocks or changes the iPhone/
Pencil-less-iPad fallback from Phase 4. The squeeze palette should open
the U3 Smart menu at the Pencil tip rather than being a second, separate
palette.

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

- ~~Shell/`MakeThickSolid` research spike~~ -- **done in U11.** It holds up
  for prismatic and revolved bodies open at a face and ships guarded; it
  can't hollow a filleted body (every mode fails or returns wrong geometry --
  refused) and a closed shell returns the cavity (refused). Still open:
  shelling after a fillet, which may need a different approach (shell the
  unfilleted body and re-apply fillets to both skins, or the SDF backend
  below).
- STEP import (§9 — read path is straightforward; the "imported body you
  can't edit parametrically" UX story is not).
- 3MF export (§9).
- IGES export (§9 — low priority, legacy).
- Second backend research: Fidget (Rust, Apache-2.0, active successor to the
  now-dormant libfive) as an SDF backend for unfailing live-preview fillets,
  per §12. Explicitly not v1; revisit only after Phase 7 ships. (Also the
  likeliest route to a shell that survives fillets -- see above.)
- ~~Sketch-on-face (§15 open question #5)~~ — **done in Phase 6b.** The
  stated reason for deferring it (topological naming) didn't survive contact:
  a face is named by a point plus a direction, re-resolved every evaluation,
  exactly like `JunctionRef.nearPoint` and `SketchRegionRef` already are.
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
- **UI tests (XCUITest), since U1:** `xcodebuild test -scheme CadApp
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro'
  -only-testing:CadAppUITests` -- 58 tests, about 17-35 minutes for the full
  run. They drive the real app (taps, drags, the numpad, plain letter keys)
  but can't type while a touch is held, and the simulator's synthesized Esc
  never reaches the app (Cmd-K only sometimes) -- those stay on Phase D's
  manual list. Element identifiers that a test taps must be unique on
  screen: the Smart menu repeats tool names (U11's Mirror/Pattern/Shell
  test bug).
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
