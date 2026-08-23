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

## Phase 0 — Repo & toolchain bootstrap

- [x] `git init`, no remote.
- [x] `.gitignore` (Xcode/SPM/CMake build output, `.xcframework` artifacts —
      never commit built binaries, only the build script per §4.2).
- [x] OCCT vendored as a submodule at `Vendor/OCCT`, pinned to the `V8_0_1`
      release tag (latest stable, non-RC), on a local branch `ipad-build` so
      any patches we need for the iOS build (§4.2, §13) are tracked and
      publishable — required by LGPL-2.1, not optional.
- [x] `CHANGELOG.md` started.
- [ ] Xcode project skeleton (SwiftUI app target + a static-library/xcframework
      target for the kernel bridge). First task of Phase 1.
- [x] Document file extension picked: `.icad` (§3.5 left this TBD). Full UTI
      registration deferred to Phase 6 — see Open decisions.

## Phase 1 — Tracer bullet (walking skeleton)

**Goal:** one real gesture, on a real iPad, produces one real STEP file that
opens cleanly elsewhere — proving every layer in the stack talks to every
other layer before any layer is built out in depth. This is M0 + M1 in full,
plus the thinnest possible slice of M2/M3/M6 — not the full milestones.

1. **OCCT build** (= M0). CMake iOS toolchain file, static lib,
   `-DBUILD_MODULE_Visualization=OFF -DBUILD_MODULE_Draw=OFF`, link only the
   toolkits in §4.1's table. Package as `.xcframework` (device + simulator
   arm64 slices). Vendor the build script at `Vendor/build-occt.sh`. Budget
   the full week the design doc calls for — this is the highest-variance
   item in the whole roadmap.
2. **C bridge skeleton** (= M0/M1). Objective-C++ layer exposing
   `k_make_box`, `k_fillet`, `k_tessellate`, `k_export_step`, `k_export_stl`,
   `k_release` per §4.3. Opaque pointers only, no C++ in the Swift-visible
   header.
3. **Headless kernel spike** (= M1, the design doc's own go/no-go gate). Box →
   fillet → STEP export, driven by a hardcoded call, run on macOS/Catalyst
   (no device needed for this step). Open the result in FreeCAD or Fusion and
   confirm selectable faces and measurable geometry. **If fillets are
   unusable here, stop and reconsider before writing any UI** — this is
   design-doc open question #1, and it is cheaper to find out now.
4. **Minimal document model** (thin slice of M2). Just enough of `Document` /
   `Node` / `Operation` to represent `box` and `fillet`, JSON encode/decode,
   no evaluator caching yet — a straight re-evaluate-everything call is fine
   at this scale.
5. **Minimal Metal renderer** (thin slice of M3). Tessellate → `MTLBuffer` →
   draw. Finger pan/pinch/rotate camera (§7.1's split — Pencil draws/selects,
   fingers move camera — applies even though there's nothing to select yet).
   No picking, no hover, no edge polylines yet; flat-shaded faces are enough
   to prove the pipeline.
6. **Minimal SwiftUI shell.** One screen: add a box, a numeric fillet-radius
   field (§7.5's typed-value rule starts here, not later), an export button
   with a share sheet for the STEP/STL file.
7. **Export** (thin slice of M6). STEP AP242 primary, STL binary for
   printing, both via `UIActivityViewController`. Files.app integration
   (`UIDocumentBrowserViewController`) is deferred to Phase 6 — a share sheet
   is enough to prove the export path works.

**Validation gate before continuing to Phase 2:**

- *Automated:* XCTest round-trip test for the minimal document JSON;
  headless kernel-bridge test asserting the fillet result `IsDone()`,
  passes `BRepCheck_Analyzer`, and has the expected volume/bounding-box
  within tolerance, run on macOS/Catalyst so it doesn't need a device or CI.
- *Manual, on an actual iPad:* build and run on-device, add a box, set a
  fillet radius by typing (not just dragging), export, open the resulting
  `.step` in FreeCAD or Fusion 360 and confirm it's clean — this is a
  smaller-scope rehearsal of the §1 success criterion and the M7 acceptance
  test, done early on purpose.

Do not start Phase 2 until both pass. This is the pause point the roadmap is
built around — small failures here are cheap to fix; the same failures found
after sketching and full operations are built on top are not.

## Phase 2 — Document model & evaluator (= M2, in full)

Full `Operation` enum (§3.3), `JunctionRef`/`EdgeFilter` resolution (§3.4),
memoized `Evaluator` (§4.6) with per-node dirty-subtree re-evaluation off the
main thread, undo/redo as document-value restoration (§10), autosave on every
committed operation.

*Automated:* evaluator memoization tests (touch a leaf, confirm only the
dirty subtree re-evaluates); undo/redo round-trip tests; `JunctionRef`
resolution tests against a shape with known edges.

## Phase 3 — Renderer completion (= M3, in full)

ID-buffer picking (offscreen R32Uint target), wide-line edge rendering
(vertex-shader quad expansion, not triangle boundaries — §6.1), pulled edge
polylines via `BRep_Tool::PolygonOnTriangulation`, adaptive tessellation on
zoom, silhouette edges, hover highlight (M2+ iPads).

*Manual only* — picking accuracy and hover feel don't automate. Checklist:
tap-select a face/edge at several zoom levels, confirm hover-before-commit
highlighting per §7.3, confirm curves stay smooth when zoomed into a fillet.

## Phase 4 — Sketching (= M4, in full)

planegcs vendored as a second submodule at `Vendor/planegcs` (added here, not
in Phase 0 — no need to carry it through the tracer bullet). Sketch entities
(line/arc/circle/rectangle), constraint set from §5.3, inference engine
(§5.4: coincident/horizontal/vertical/parallel/tangent snapping with ghosted
glyphs and shake-to-reject), raw `UITouch` Pencil handling (§7.2 —
`coalescedTouches`, `predictedTouches`, explicitly not PencilKit).

This is the design doc's own largest single chunk (3–4 weeks estimated) and
the one most likely to blow its estimate — inference quality is a feel
problem, not a correctness problem, and feel problems don't converge on a
schedule.

*Automated:* planegcs constraint-solve unit tests (known input → expected
solved positions) run headless. *Manual:* inference-feel checklist per
entity type, on-device with an actual Pencil — this cannot be judged in a
simulator.

## Phase 5 — Full operations & failure UX (= M5 + §8, in full)

Extrude, revolve, boolean, chamfer wired end-to-end. Failure UX as a
first-class feature per §8.1: keep-last-good-shape on failure, heuristic
diagnosis (radius-vs-edge-length, converging-fillet-count, near-tangent-face
checks), fuzzy-retry ladder on boolean failure (1e-6 → 1e-5 → 1e-4, logged),
one-tap chamfer fallback on fillet failure. Tolerance-inflation tracking and
opportunistic `ShapeFix_Shape` per §8.2. `shell`/`MakeThickSolid` is
explicitly **not** in this phase — §11 flags it as fragile enough to be its
own research spike; it stays in the v2 backlog below.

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
on snap, double-tap → last two tools).

## Phase 7 — v1 acceptance: the L-bracket test (= M7)

Model the §1 success criterion for real: filleted L-bracket, two counterbored
holes, under five minutes, Pencil-only, STEP opens clean in Fusion 360 with
selectable faces and measurable bores. This is the actual v1 ship gate, not
Phase 1's rehearsal of it. If it takes longer or the STEP is dirty, iterate
before adding anything from the backlog below.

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
- **Rendering, picking, hover, Pencil gestures, inference feel, haptics:**
  cannot be automated meaningfully. Each phase above ends with a manual
  on-device checklist instead of a test suite; these checklists should live
  as PR/changelog entries (what was tested, on which iPad, pass/fail), not
  be treated as satisfied by the automated suite passing.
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
3. **OCCT version pin** — defaulted to `V8_0_1` (latest stable tag as of
   2026-08-23) since the design doc didn't specify one. Flag if you want a
   different version.
