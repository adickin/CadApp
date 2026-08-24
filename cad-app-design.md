# iOS/iPadOS Pencil-First CAD — Design & Specification

**Status:** Draft v0.2
**Target:** iOS/iPadOS 17+. Apple Silicon iPads (M1 and later) are the
primary, Pencil-optimized target. iPhone ships the same UI and the same
document/kernel/rendering stack, with a finger-only interaction fallback
(§7.6) — no iPhone has ever supported Apple Pencil, so it cannot use §7.1–7.4
as written. See ROADMAP.md's "Platform target" section for the decision
history.
**Kernel:** Open CASCADE Technology (OCCT), LGPL-2.1 + OCCT Exception
**License intent:** Fully open source, App Store distributable

---

## 1. Goals and Non-Goals

### Goals

- Direct-modeling solid CAD on iOS/iPadOS, one UI and one interaction
  codebase shared across iPad and iPhone. Driven primarily by Apple Pencil
  on Pencil-capable iPads; a finger-only fallback (§7.6) covers iPhone and
  any iPad without a paired Pencil.
- Core operation set: sketch → extrude → revolve → boolean → chamfer → fillet.
- Exact B-rep internally; STEP export that a machine shop can actually use.
- No subscription, no account, no cloud dependency. Files are local and open-format.
- Kernel is an implementation detail behind a stable document model.

### Non-Goals (v1)

- Assemblies, mates, or multi-part documents.
- Full parametric history with topological naming. See §4.5 for the bounded subset.
- Drawings, dimensioning sheets, GD&T, BOM.
- Surfacing, sheet metal, lofts, sweeps along complex paths.
- Collaboration, sync, or version control beyond the file format being diffable.

### Success criterion for v1

A user can model a filleted L-bracket with two counterbored holes in under five
minutes using only the Pencil, and export a STEP file that opens cleanly in
Fusion 360 with selectable faces and measurable bores.

This stays the flagship gate — it's the Pencil-optimized experience the
product is designed around, and iPad + Pencil is the primary target. iPhone
parity is a secondary, lighter check: the same document/kernel/export stack
producing a correct (if slower to reach, given the smaller screen and
finger-only input) result on a simpler part, using §7.6's fallback.

---

## 2. Architectural Overview

The central decision: **the document is the source of truth, not the geometry.**

```
┌─────────────────────────────────────────────┐
│  UI Layer (SwiftUI + UIKit)                 │
│  Pencil input, gestures, tool palette       │
└───────────────┬─────────────────────────────┘
                │
┌───────────────▼─────────────────────────────┐
│  Document Model (Swift, pure value types)   │
│  Feature DAG · stable node IDs · params     │
│  ← the only thing that gets saved           │
└───────────────┬─────────────────────────────┘
                │
    ┌───────────┴────────────┐
    │                        │
┌───▼──────────────┐  ┌──────▼───────────────┐
│ Sketch Solver    │  │  Kernel Translator   │
│ (planegcs)       │  │  Document → OCCT     │
│ 2D constraints   │  │  pure function       │
└──────────────────┘  └──────┬───────────────┘
                             │
                    ┌────────▼─────────┐
                    │  OCCT (C++)      │
                    │  via C bridge    │
                    └────────┬─────────┘
                             │
              ┌──────────────┼──────────────┐
              │              │              │
      ┌───────▼──────┐ ┌─────▼─────┐ ┌──────▼──────┐
      │ Tessellation │ │  Picking  │ │   Export    │
      │ → Metal      │ │  BVH/ID   │ │ STEP / STL  │
      └──────────────┘ └───────────┘ └─────────────┘
```

### Why this shape

1. **Swappable kernels.** A libfive/Fidget backend can be added later as a second
   translator without touching the UI or document layers. See §12.
2. **Pure translation.** `translate(document) -> Shape` has no hidden state. This
   makes memoization, background validation, and undo trivially correct.
3. **Portable persistence.** The saved file contains parameters, never geometry.
   Nothing in it is coupled to an OCCT version.

### The one rule

**Never store evaluated geometry in the document.** The moment a `TopoDS_Shape`,
a triangle buffer, or an edge index is persisted into the document model, it is
coupled to the kernel that produced it and the abstraction is dead.

---

## 3. Document Model

### 3.1 Structure

The document is a **directed acyclic graph** of feature nodes, not a flat list.
A fillet references the nodes whose junction it rounds; a boolean references two
subtrees.

```swift
struct Document {
    var formatVersion: Int          // bump on breaking change, always present
    var units: Unit                 // .millimeters (only option in v1)
    var nodes: [NodeID: Node]
    var roots: [NodeID]             // nodes not consumed by another node
    var datums: [DatumID: Datum]
    var sketches: [SketchID: Sketch]
}

struct Node {
    let id: NodeID                  // UUID, assigned at creation, never reused
    var operation: Operation
    var inputs: [NodeID]
    var isSuppressed: Bool
}
```

### 3.2 Stable IDs are load-bearing

`NodeID` is a UUID assigned at node creation. It is never reused, never derived
from tree position, and never regenerated on edit.

This is what makes editing safe. It is also the reason we can avoid the
topological naming problem entirely — we refer to *operations*, which are stable,
rather than to *edges and faces*, which are not.

### 3.3 Operations (v1)

```swift
enum Operation {
    // Primitives
    case box(origin: Point3, size: Vector3, datum: DatumID)
    case cylinder(base: Point3, axis: Vector3, radius: Double, height: Double)

    // Sketch-driven
    case extrude(sketch: SketchID, distance: Double, direction: ExtrudeDirection)
    case revolve(sketch: SketchID, axis: AxisRef, angle: Double)

    // Combination
    case boolean(op: BooleanOp, target: NodeID, tool: NodeID)

    // Modification
    case fillet(junction: JunctionRef, radius: Double)
    case chamfer(junction: JunctionRef, distance: Double, angle: Double?)
    case shell(faces: [FaceRef], thickness: Double)   // v2, see §11 risks

    // Placement
    case transform(node: NodeID, matrix: Matrix4)
}
```

### 3.4 The fillet reference problem

**This is the single most important design decision in the document format.**

OCCT wants "fillet edges 12, 13, 47 of this solid." That is exactly the wrong
thing to persist: edge indices are invalidated by any upstream parameter change.
Storing them imports the topological naming problem into our own file format.

Instead, store the **junction**, defined in terms of stable node IDs:

```swift
enum JunctionRef {
    /// All edges shared between the boundaries of nodes A and B.
    case between(NodeID, NodeID)

    /// All edges of node A satisfying a geometric predicate.
    case selection(node: NodeID, filter: EdgeFilter)
}

enum EdgeFilter {
    case all
    case convex
    case concave
    case parallelTo(Vector3)
    case nearPoint(Point3, tolerance: Double)   // resolved at translate time
    case tangentChainFrom(seedPoint: Point3)
}
```

The translator resolves a `JunctionRef` into concrete `TopoDS_Edge` handles at
translation time, using `BRepAlgoAPI` history to find the shared boundary. Those
handles are ephemeral. They never touch the document.

`nearPoint` deserves a note: when the user taps an edge, we record the 3D point
they tapped, not the edge index. On re-evaluation we find the nearest edge to
that point. It is a heuristic, but it degrades gracefully — a small parameter
change moves the edge slightly and we still find it.

### 3.5 Serialization

JSON, pretty-printed, one node per object, sorted keys. Rationale:

- Diffable in git. Node IDs are stable, so a parameter change is a one-line diff.
- Human-inspectable when debugging a translation failure.
- Trivially versioned.

File extension `.???` (TBD), UTI declared, Files.app integration via
`UIDocumentBrowserViewController`.

Size is a non-issue — a complex part is a few hundred nodes, i.e. tens of KB.

---

## 4. Kernel Layer

### 4.1 OCCT modules required

Link only these toolkits. The rest, especially the visualization stack, is dead
weight on iOS.

| Module | Toolkits | Purpose |
|---|---|---|
| Foundation Classes | TKernel, TKMath | Base types, memory, math |
| Modeling Data | TKG2d, TKG3d, TKGeomBase, TKBRep | Geometry & topology |
| Modeling Algorithms | TKGeomAlgo, TKTopAlgo, TKPrim, TKBO, TKBool, TKFillet, TKOffset, TKShHealing | Ops |
| Mesh | TKMesh | `BRepMesh_IncrementalMesh` tessellation |
| Data Exchange | TKXSBase, TKSTEP, TKSTEPBase, TKSTEPAttr, TKSTEP209, TKSTL | STEP/STL I/O |

**Explicitly excluded:** TKService, TKV3d, TKOpenGl, TKMeshVS, TKDraw, and all
Tcl/Tk dependencies. We render ourselves in Metal.

Expect roughly 40–80 MB of arm64 static library after stripping and dead-code
elimination. Acceptable, but keep an eye on it — App Store cellular download
limits have historically been a moving target.

### 4.2 Build

- CMake with an iOS toolchain file, `-DBUILD_LIBRARY_TYPE=Static`.
- C++17, exceptions enabled (OCCT depends on them heavily), RTTI enabled.
- `-DBUILD_MODULE_Visualization=OFF -DBUILD_MODULE_Draw=OFF`
- `-DUSE_FREETYPE=OFF -DUSE_TK=OFF -DUSE_TBB=OFF`
- Package as `.xcframework` (arm64 device + arm64 simulator slices).
- Vendor the build script in-repo. This will not be reproducible from memory in
  six months.

**Budget a full week for this.** It is the single most annoying part of the
project and it comes first, before anything visible works.

### 4.3 Swift ↔ C++ bridging

Do **not** rely on Swift's direct C++ interop for OCCT. Its handle system
(`opencascade::handle<T>`), template depth, and CDL-derived class hierarchy will
defeat the importer.

Instead: a hand-written C API in an Objective-C++ (`.mm`) layer.

```c
// KernelBridge.h — plain C, importable by Swift with zero friction
typedef struct KShape KShape;

KShape*  k_make_box(double dx, double dy, double dz);
KShape*  k_extrude(const KProfile* profile, double distance);
KShape*  k_boolean(KShape* target, KShape* tool, KBooleanOp op);
KResult  k_fillet(KShape* shape, const KEdgeSet* edges, double radius);
void     k_release(KShape*);

KResult  k_tessellate(KShape*, double deflection, KMeshOut* out);
KResult  k_export_step(KShape*, const char* path);
```

Keep the bridge **narrow and value-oriented**. Opaque pointers across the
boundary, ownership explicitly transferred, no C++ types in headers Swift sees.

### 4.4 Every kernel call is a fallible transaction

OCCT fails by returning an invalid shape, not by throwing. Wrap accordingly:

```
1. Run the operation.
2. Check IsDone().
3. Run BRepCheck_Analyzer on the result.
4. Run ShapeUpgrade_UnifySameDomain to merge co-planar faces left by booleans.
   ── Skipping this leaves spurious edges that will break fillets downstream.
5. On any failure: discard, retain last known-good shape, surface a diagnostic.
```

Step 4 is not optional. It is the most commonly skipped step and the most common
root cause of "my fillet worked yesterday."

### 4.5 History: the bounded subset

We are **direct modeling**, with one concession.

Full parametric history requires persistent naming, which OCCT does not provide
and which is a multi-year subsystem. Shapr3D only added history because Parasolid
ships that machinery. We are not doing it.

What we *do* support, because the document DAG gives it to us for free:

- **Edit any node's scalar parameters** (extrude distance, fillet radius, hole
  diameter) and re-translate the whole document. Cheap because nodes are
  memoized — only the dirty subtree re-evaluates.
- **Edit a sketch** and re-translate. The sketch is referenced by ID, so the
  extrusion that consumed it picks up the change.
- **Suppress/unsuppress** a node.
- **Delete a leaf node.**

What we do **not** support:

- Reordering nodes.
- Inserting a node into the middle of the graph.
- Any edit that changes topology in a way that invalidates a downstream
  `JunctionRef` — these fail loudly with "fillet on node 7 could not be
  resolved," and the user reapplies it.

This covers the large majority of what people actually want from parametric
editing, at a fraction of the cost.

### 4.6 Evaluation and caching

```swift
protocol KernelBackend {
    func evaluate(_ node: Node, inputs: [Shape]) throws -> Shape
}

final class Evaluator {
    private var cache: [NodeID: (paramHash: Int, shape: Shape)]

    func evaluate(_ doc: Document) -> EvaluationResult
    // memoized per node; a node re-evaluates iff its own params or any
    // ancestor's output changed
}
```

Evaluation runs **off the main thread**. Editing a fillet radius near the root
of a deep graph can take seconds; the UI must stay live and show the previous
good geometry until the new one lands.

---

## 5. Sketch Layer

Entirely kernel-independent. This is a self-contained 2D subsystem.

### 5.1 Entities

Line, arc, circle, rectangle (as four constrained lines), spline (v2).

### 5.2 Constraint solver

**planegcs**, extracted from FreeCAD. LGPL-2.1, C++, well-tested, and it is the
only mature open 2D GCS that isn't GPL.

> Note: plain LGPL-2.1 lacks OCCT's static-linking exception. For App Store
> distribution, satisfy §6 by publishing object files or — simpler — publish the
> whole app source, which we are doing anyway.

Alternative considered and rejected: SolveSpace's `libslvs` is GPL-3.0, which
conflicts with App Store terms.

### 5.3 Constraint set (v1)

Coincident, horizontal, vertical, parallel, perpendicular, tangent, equal,
concentric, distance, angle, radius.

### 5.4 Inference

The solver is only half of it. The other half is **guessing what the user meant**
before they ask. On stroke completion, run inference:

- Endpoint within snap radius of an existing point → coincident.
- Line within 3° of axis → horizontal/vertical.
- Line within 3° of another line's direction → parallel.
- Arc endpoint meeting a line → tangent.

Show inferred constraints as ghosted glyphs during the stroke and commit on
lift. Let the user reject with a shake gesture or a tap on the glyph.

This is where the app feels smart or dumb. Budget real time here.

---

## 6. Rendering

Custom Metal renderer. SceneKit and RealityKit are wrong for CAD — they are
scene graphs for content, not for precise engineering display.

### 6.1 Pipeline

1. `BRepMesh_IncrementalMesh` tessellates faces to triangles at a deflection
   tuned to on-screen size.
2. **Pull edge polylines separately** via `BRep_Tool::PolygonOnTriangulation`.
   Rendering edges as triangle boundaries produces staircased lines and looks
   amateur. This is the single biggest visual-quality lever.
3. Upload to `MTLBuffer`. Re-tessellate only dirty nodes.

### 6.2 Requirements

- **Per-entity ID buffer** for picking. Render face/edge IDs to an offscreen
  R32Uint target; picking is a single texel read. Far more robust than raycasting
  against the BVH, and it gets hover-picking for free.
- **Wide-line rendering.** Metal has no line width. Expand edges to screen-space
  quads in a vertex shader. Edges need ~2pt at Pencil-tap accuracy.
- **Adaptive deflection.** Re-tessellate on significant zoom change so curves
  stay smooth when the user zooms into a fillet.
- **Silhouette edges** for readability on curved surfaces.
- Matte, low-specular shading. Reflective CAD models are unreadable.

### 6.3 Precision

**Keep the working model near the origin.** OCCT tolerance is absolute, not
relative — a part at (1e6, 0, 0) has burned its mantissa on the offset and will
behave measurably worse than the same part at origin. Apply placement transforms
at render and export only, never bake them into the working solid.

Work in millimetres internally regardless of display units.

---

## 7. Pencil Interaction

The differentiating layer, and the most tractable one.

### 7.1 The core rule

**Pencil draws and selects. Fingers move the camera. Never both.**

This is Shapr3D's central UX insight and it is worth copying wholesale. It
removes all mode ambiguity and it means the user never has to put the Pencil
down.

This rule assumes a Pencil is present. It is the whole interaction model for
§7.2–7.5. On a device with no Pencil in the picture — every iPhone, or an
iPad with none paired — there is no touch-type signal to disambiguate
"navigate" from "draw/select," so this rule cannot apply as written. §7.6
covers what replaces it there.

### 7.2 Input plumbing

- Raw `UITouch` with `type == .pencil`. **Not PencilKit** — that is a handwriting
  and annotation framework, wrong abstraction entirely.
- `preciseLocation(in:)` for sub-point accuracy.
- `coalescedTouches` for full 240Hz stroke fidelity.
- `predictedTouches` to hide latency on ink trails.
- `altitudeAngle` / `azimuthAngle` available if we want tilt-driven behaviour.

### 7.3 Hover (M2+ iPads) — the real unlock

Pencil hover solves the problem that kills most touch CAD: **your hand covers the
thing you are trying to select.**

With hover we can:

- Highlight the snap target *before* the tip lands.
- Show the dimension readout that a tap would commit.
- Preview which edges a fillet would apply to.

Commit only happens on contact. The user always sees the outcome before
committing to it. Design the whole selection model around this.

### 7.4 Pencil Pro

- **Squeeze** (`UIPencilInteraction`) → contextual tool palette at cursor.
- **Barrel roll** (`rollAngle`) → rotate the sketch plane, or scrub a dimension.
- **Haptics** → snap confirmation. Subtle tick on constraint inference. This is
  cheap to add and disproportionately improves the feel.
- **Double-tap** → toggle last two tools.

### 7.5 Precision input

Every operation with a scalar must accept a typed value. Drag to approximate,
then a numeric field appears near the cursor for the exact number. Never make the
user drag to hit 18.00mm.

### 7.6 Devices without a Pencil (iPhone, and any Pencil-less iPad)

§7.1's rule — Pencil draws/selects, fingers navigate — needs a touch-type
signal that doesn't exist here. Replace it with an explicit tool mode instead
of an implicit one:

- **A persistent tool state** (which sketch/select/modify tool is active, if
  any) decides what a one-finger touch does. No active tool → one finger
  orbits, matching the camera behavior already built in Phase 1. An active
  sketch/select tool → one finger draws or selects, and camera navigation
  moves entirely to **two-finger gestures**: two-finger drag pans, pinch
  zooms, two-finger twist orbits. The renderer's existing camera code
  (`Camera.orbit/pan/zoom`) is reused unchanged — only which gesture drives
  which camera method changes when a tool is active.
- This is a mode switch the Pencil-equipped path never needs, so it is a
  genuinely different interaction, not a re-skin. It needs its own feel
  pass, not just a recompile — budget real time for it in Phase 4 alongside
  Pencil inference tuning, not as an afterthought once Pencil sketching
  works.
- Hover (§7.3) has no equivalent — touch has no hover state. Selection
  feedback on touch-only devices has to happen after contact, not before;
  expect selection precision to be measurably worse than on a Pencil-hover
  iPad, and lean harder on generous snap radius and undo being cheap (§10)
  to compensate.
- Everything below §7.6 — the document model, kernel, evaluator, renderer,
  export — is identical on every device. Only the input layer branches on
  "is a Pencil in play right now," and that branch point should be as narrow
  as possible: one place that decides which gesture means what, not
  parallel code paths through the UI.
- Screen size is a real open question, not a solved one. A sketch that's
  comfortable to edit on an 11" iPad is cramped on an iPhone SE. No minimum
  supported iPhone is fixed yet — treat this as something Phase 4's manual
  testing settles empirically (does sketch editing actually work on the
  smallest current iPhone, or does it need a "view and light param edits
  only" fallback tier on very small screens), not something to guess at now.

---

## 8. Failure UX

**This is a first-class feature, not an error path.** OCCT will refuse operations,
and it will do so without explanation. `IsDone() == false` is the entire error
message we get. How we handle that largely determines whether the app feels
professional or broken.

### 8.1 Strategy

1. **Never lose the user's work.** Failed operation → keep last good shape, node
   is marked failed in the graph, user keeps working.
2. **Heuristic diagnosis.** Since OCCT will not tell us why, guess — and hedge:
   - Radius ≥ half the shortest adjacent edge → "radius may be too large for
     this feature."
   - Junction has ≥3 converging filleted edges → "corner blends at this vertex
     are not well supported; try filleting fewer edges."
   - Boolean on near-tangent faces → "faces are nearly touching."
3. **Fuzzy retry ladder.** On boolean failure, retry with
   `BRepAlgoAPI::SetFuzzyValue()` escalating through, say, 1e-6 → 1e-5 → 1e-4.
   Log which value succeeded. Warn the user if a coarse value was needed, since
   accumulated tolerance inflation will bite them later.
4. **Chamfer fallback.** `MakeChamfer` is materially more robust than
   `MakeFillet`. On fillet failure, offer "try a chamfer instead" as a one-tap
   action.

### 8.2 Tolerance inflation

OCCT is a *tolerant* B-rep: every vertex and edge carries its own tolerance, and
boolean operations widen them. After enough operations, a vertex's tolerance
sphere can swallow adjacent features and nothing works any more.

Mitigations:

- Track max tolerance in the shape after each op. Warn above a threshold.
- Run `ShapeFix_Shape` opportunistically to tighten.
- Because we re-evaluate from the document DAG rather than mutating a solid in
  place, we get a **clean rebuild for free** — this is a real structural
  advantage over apps that accumulate edits on a single shape.

---

## 9. Export

| Format | Writer | Notes |
|---|---|---|
| STEP AP242 | `STEPControl_Writer` | Primary. Exact B-rep, machinist-usable. |
| STEP AP214 | same | Fallback for older software. |
| STL (binary) | `StlAPI_Writer` | For printing. Tessellation deflection exposed. |
| 3MF | custom | v2. Better than STL, carries units and colour. |
| IGES | `IGESControl_Writer` | Low priority, legacy. |

STEP is a **dumb solid** — exact geometry, no feature history. That is expected
and correct; every CAD package's history format is proprietary. The recipient
gets selectable faces and measurable bores, which is the whole point.

Import is v2. STEP read via `STEPControl_Reader` is straightforward, but
"imported body you cannot edit parametrically" needs its own UX story.

---

## 10. Persistence, Undo, Files

- **Undo/redo** operates on the document, not on geometry. Each edit is a
  document diff. Because the document is a value type, undo is just restoring a
  previous value — cheap and correct.
- Coalesce drag operations into a single undo entry on gesture end.
- **Autosave** on every committed operation. Document is small; this is free.
- `UIDocumentBrowserViewController` for Files.app integration. No custom file
  manager, no proprietary library.
- Register a UTI conforming to `public.json`.

---

## 11. Risks

| Risk | Severity | Mitigation |
|---|---|---|
| **Fillet failures on real parts** | High | Chamfer fallback, heuristic diagnostics, single-edge-first UX. Accept a nonzero failure rate. |
| **OCCT build week** | Medium | Do it first, script it, vendor the script. |
| **`MakeThickSolid` (shell) is very fragile** | High | Push to v2 and treat as a research spike, not a feature. Fails on variable curvature and self-intersecting offsets — i.e. most real parts. |
| **Boolean performance at high face count** | Medium | Core intersection is serial. Fine at hobby complexity. No live boolean preview during drag; use ghost-then-commit. |
| **OCCT single-maintainer concentration** | Medium | ~430 commits/yr but ~75% from one maintainer. We are pinned to a version anyway; treat upstream as a bonus. |
| **Binary size** | Low | Aggressive toolkit trimming, dead-strip, check download limits. |
| **Selection precision on touch** | Medium | ID-buffer picking + hover preview + generous snap radius. |
| **Memory / jetsam** | Low | Discard tessellation for off-screen nodes; document itself is tiny. |
| **No-Pencil interaction on iPhone (and Pencil-less iPads)** | Medium–High | Explicit tool-mode switch replacing touch-type disambiguation (§7.6). No hover equivalent — selection precision will be worse than Pencil+hover. Needs its own feel-tuning pass in Phase 4, not just a recompile of the Pencil path. |
| **iPhone screen size for sketch editing** | Medium | Unresolved — no minimum supported iPhone is fixed. Settle empirically during Phase 4 manual testing; fall back to a view/light-edit-only tier on very small screens if full sketching proves unusable. |

---

## 12. Future: Second Backend

The document abstraction exists so that an implicit/SDF backend can be added
later. Not v1, but the option is worth preserving.

**Why it is attractive:** SDF fillets cannot fail (`smin` has no failure mode),
evaluation is GPU-parallel so live preview during drag becomes possible, and the
op tree maps directly onto our document DAG.

**Why it is not v1:** no STEP export path (recovering analytic surfaces from a
field is a research problem), selection requires inventing infrastructure OCCT
gives us free, and libfive is effectively dormant — 2 commits in the trailing
twelve months, last push Nov 2025. Matt Keeter's active successor is **Fidget**
(Rust, Apache-2.0, JIT-compiled SDF evaluation), which is the thing to evaluate
if this is revisited.

**The eventual hybrid, if pursued:** SDF backend owns interaction (instant
preview, unfailing fillets), OCCT owns export and truth (exact B-rep, STEP, mass
properties). Background OCCT validation warns "this will not export cleanly"
while the user can still change the radius — better than either alone.

Caveat: a `smin` blend and a rolling-ball fillet are geometrically different
surfaces, so preview and export would not match exactly. Tolerable for modest
fillets on mechanical parts; not for heavy organic blending.

---

## 13. Licensing Obligations

| Component | License | Obligation |
|---|---|---|
| OCCT | LGPL-2.1 + OCCT Exception 1.0 | Prominent notice that the app uses Open CASCADE Technology (a trademark of Open Cascade); ship the license text; publish any modifications to OCCT source. **No fees, no royalties.** The exception explicitly permits distributing object code incorporating OCCT headers under terms of our choice — this is what makes static linking into an iOS binary clean. |
| planegcs | LGPL-2.1 | No static-linking exception. Satisfied by publishing full app source. |
| Eigen | MPL-2.0 | Notice. |
| Our app | TBD — MPL-2.0 or Apache-2.0 suggested | Avoid GPL-family: conflicts with App Store terms. |

Build config changes and toolkit selection are **not** modifications to OCCT.
Patches to OCCT `.cxx` sources are, and must be published.

Ship an acknowledgements screen with full license texts.

---

## 14. Milestones

**M0 — Toolchain (1 week)**
OCCT arm64 xcframework building reproducibly. C bridge skeleton. A cube appears
on screen via Metal. Nothing else.

**M1 — Kernel spike (1 week)**
Headless: box → cylinder → cut → fillet → STEP export, driven by a hardcoded
document. Open the result in Fusion and confirm it is clean. **This is the
go/no-go gate** — if fillets are unusable here, reconsider before building UI.

**M2 — Document + evaluator (2 weeks)**
Document model, JSON serialization, memoized evaluator, undo. Still no sketching;
drive it from primitives.

**M3 — Renderer (2–3 weeks)**
Metal pipeline, edge polylines, ID-buffer picking, camera gestures, hover
highlight.

**M4 — Sketching (3–4 weeks)**
planegcs integration, sketch entities, constraint inference, Pencil stroke
handling, and the finger-only fallback for devices without a Pencil (§7.6).
The biggest single chunk, and the fallback is a second feel-tuning pass, not
a footnote on the first.

**M5 — Operations (2–3 weeks)**
Extrude, revolve, boolean, fillet, chamfer wired end-to-end with failure UX.

**M6 — Export & polish (2 weeks)**
STEP/STL export, Files.app, acknowledgements, Pencil Pro affordances.

**M7 — The L-bracket test**
Model the §1 success criterion. If it takes more than five minutes or the STEP
is dirty, iterate before adding anything new.

---

## 15. Open Questions

1. Does `BRepFilletAPI` failure rate on realistic parts land at 5% or 30%? M1
   answers this and it materially changes the product.
2. Is `JunctionRef.nearPoint` resolution stable enough in practice, or does it
   need a richer geometric signature?
3. Tessellation deflection: fixed, or adaptive to zoom? Adaptive costs
   re-tessellation on zoom; fixed costs visual quality at close range.
4. Should sketches live inside the DAG as nodes, or in a side table referenced by
   ID? Currently specified as a side table (§3.1) — revisit if sketch-on-face
   requires the sketch to depend on solid geometry.
5. Sketch-on-face at all in v1? It requires referencing a face, which reintroduces
   the naming problem we carefully avoided. Possibly datum-planes-only for v1.
6. Binary size after trimming — measure at M0, before it is expensive to change.
7. What's the oldest/smallest iPhone worth supporting? No floor is set yet
   (§7.6, §11). Full sketching may simply not work below some screen size —
   settle this empirically in Phase 4, not by picking a number now.
