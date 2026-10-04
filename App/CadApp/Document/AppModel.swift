import Foundation
import simd
import CadKernel

/// ROADMAP.md Phase 4: which sketch/select tool (if any) is active. Drives
/// the SS7.6 mode switch -- no active tool -> one finger orbits (unchanged
/// Phase 1 behavior); an active tool -> one finger (or a Pencil touch,
/// always, per SS7.1) draws, camera navigation moves to two-finger
/// gestures. `.select` isn't its own case: tapping to pick already works
/// whenever `toolMode == .none` (Phase 3); tapping an *entity within an
/// active sketch* (Phase 5's dimensioning, see `selectNearestEntity`) works
/// whenever a draw tool is active, distinguished from drawing by whether the
/// touch moved (a tap) or dragged (a stroke).
enum ToolMode: Equatable {
    case none
    case line
    case rectangle
    case circle
}

/// ROADMAP.md Phase 5: which primitive "Add Body" appends.
enum PrimitiveKind: Equatable {
    case box
    case cylinder
}

/// Whether the active sketch's profile becomes an extrude or a revolve
/// feature on commit.
enum SketchOpMode: Equatable {
    case extrude
    case revolve
}

enum FilletChamferKind: Equatable {
    case fillet
    case chamfer
}

/// What an extrude/revolve of a sketch region turns into (ROADMAP.md Phase
/// 6b). `.newBody` is Phase 6a's behavior, kept as the default: the solid is
/// staged, and the user decides later how (or whether) to combine it.
/// `.join`/`.cut` do the boolean in the same action -- the natural thing to
/// want once you can sketch on a face, where "draw a pocket, extrude it into
/// the material, subtract" is three steps for one intent. They append the
/// extrude and the boolean together, so undo takes back the whole gesture.
enum ExtrudeResult: Equatable {
    case newBody
    case join
    case cut

    var booleanOp: BooleanOp? {
        switch self {
        case .newBody: return nil
        case .join: return .union
        case .cut: return .subtract
        }
    }
}

/// What a Select-mode touch-down grabbed (ROADMAP.md Phase 5e/5g) -- a
/// sketch point (drag to move it, per Phase 5e) or a line entity's
/// dimension (drag to offset it away from the line, per Phase 5g).
/// `MetalView.Coordinator.grabbableTarget(at:in:)` decides which, if
/// either, a given touch found.
enum SketchGrabTarget: Equatable {
    case point(SketchPointID)
    case dimension(SketchEntityID)
    /// The body of whatever is currently selected (a line, circle, or a whole
    /// closed shape) -- drag to move it.
    case selection
}

/// A line entity's current dimension-line endpoints in local sketch-plane
/// coordinates -- `a`/`b` themselves when its `dimensionPlacements` entry
/// has a 0 perpendicular offset (inline, the default), else offset
/// perpendicular by that amount. Used by `MetalView.Coordinator`'s grab
/// hit-test (`activeDimensionLinePositions`).
struct DimensionLineSegment {
    let a: Point2
    let b: Point2
}

/// Where a line entity's dimension currently sits relative to the line it
/// measures (ROADMAP.md Phase 5g, widened Phase 5i) -- a dragged dimension
/// moves in two independent ways, so both components come out of the one
/// drag: `perpendicular` slides the whole annotation (line, arrows, label)
/// off the geometry for readability, while `alongFraction` slides *just the
/// number* between the two arrowheads, which is what "move the label around
/// inside the line" means. `.inline` (perpendicular 0, centred) is the
/// default for every dimension that has never been dragged.
struct DimensionPlacement: Equatable {
    /// Signed distance (mm, sketch-plane) along the line's left normal.
    var perpendicular: Double
    /// 0...1 along `a`->`b`; 0.5 is the midpoint, the classic centred number.
    var alongFraction: Double

    static let inline = DimensionPlacement(perpendicular: 0, alongFraction: 0.5)
}

/// A sketch entity's current length/radius, positioned in world space for
/// `Renderer.project(_:viewSize:)` to place as an always-visible, tappable
/// on-screen label (ROADMAP.md Phase 5b) -- computed by `AppModel`, fed
/// through `MetalView`/`Renderer` unchanged, projected to screen space every
/// frame in `Renderer.draw(in:)` alongside the existing `onDistanceChanged`
/// hook.
struct SketchDimensionLabel {
    let id: SketchEntityID
    let text: String
    let worldPosition: SIMD3<Float>
}

/// cad-app-design.md SS3.4's `EdgeFilter.all` (today's only mode through
/// Phase 4) vs `.nearPoint` driven by an actual viewport edge pick (Phase 5).
enum EdgeSelectionMode: Equatable {
    case all
    case tapToSelect
}

/// App state for the Phase 5 feature timeline -- ROADMAP.md's "full
/// operations": box/cylinder primitives, sketch extrude/revolve, boolean
/// union/subtract/intersect, and fillet/chamfer (all-edges or a tapped
/// edge) are all user-appendable, not a fixed box+fillet demo chain.
/// `Document`/`DocumentHistory` (CadKernel) stay the sole source of truth;
/// `features`/`stagedBody`/`sketches` here are just the in-memory shape
/// `AppModel` builds one from and rebuilds itself from after every
/// commit/undo/redo (`syncFieldsFromHistory`) -- mirroring, and replacing,
/// Phases 1-4's hardcoded `boxID`/`filletID`/`extrudeNodeID` fields.
@MainActor
final class AppModel: ObservableObject {
    /// The linear, displayed feature chain -- `features.last` is always the
    /// "tip" every append/fillet/boolean/etc. builds on. `FeatureTimeline`
    /// (CadKernel) is the pure function that rebuilds this from a `Document`
    /// after undo/redo; `AppModel` is the only place that *appends* to it.
    @Published var features: [FeatureStep] = []

    /// Freestanding bodies (primitives or sketch extrudes/revolves) not yet
    /// consumed by a boolean, none of them further filleted/chamfered before
    /// being merged in. Phase 5 allowed exactly one at a time; ROADMAP.md
    /// Phase 6a widened it to a list, because extruding two regions of one
    /// sketch to two different depths -- the whole point of region selection
    /// -- necessarily puts two un-combined bodies in flight at once.
    @Published var stagedBodies: [FeatureStep] = []

    /// Which staged body (if any) is being looked at *alone* right now,
    /// before combining it -- a *display-only* selection (see
    /// `runEvaluation`/`previewStagedBody`), never committed to
    /// `DocumentHistory`/autosave, so flipping it back and forth never
    /// creates undo entries.
    @Published var previewingStagedBodyID: NodeID?

    /// Bodies a boolean has already consumed as its `tool`. Not displayed and
    /// not part of the linear timeline, but they must still be *in the
    /// document*: a `.boolean`'s tool is a `NodeID`, and evaluating one whose
    /// tool node isn't in `Document.nodes` fails with `.missingNode`.
    ///
    /// Before Phase 6b, `combineWithStagedBody` dropped the body from
    /// `stagedBodies` without putting it anywhere else, so `makeDocument`
    /// (which builds `nodes` from `features + stagedBodies`) emitted a
    /// boolean pointing at a node that didn't exist -- every combine
    /// produced a failed node and left the previous shape on screen.
    /// `syncFieldsFromHistory` rebuilds this from the document the same way
    /// it rebuilds the other two lists: nodes outside the chain that
    /// something else references.
    @Published private(set) var consumedBodies: [FeatureStep] = []

    @Published var mesh: Mesh?
    @Published var edges: EdgePolylines?
    @Published var canUndo = false
    @Published var canRedo = false
    @Published var selectionLabel: String?

    /// Per-node failure messages/warnings from the last evaluation, keyed by
    /// `FeatureStep.nodeID` -- since evaluating the tip transitively
    /// evaluates every node it depends on, this covers the whole displayed
    /// chain, not just the tip. `evaluationErrors` are hard failures
    /// (`EvaluationError`, SS8.1's "keep the last-good shape, mark the node
    /// failed"); `evaluationDiagnostics` are soft warnings (SS8.1/8.2: a
    /// boolean that needed a coarser fuzzy value, a shape whose tolerance
    /// crossed the warning threshold) -- a node can carry either, both, or
    /// neither.
    @Published var evaluationErrors: [NodeID: String] = [:]
    @Published var evaluationDiagnostics: [NodeID: String] = [:]

    // MARK: - Phase 5: add body / boolean / fillet-chamfer UI state

    @Published var newBoxSize = Vector3(x: 40, y: 30, z: 20)
    @Published var newCylinderRadius: Double = 5
    @Published var newCylinderHeight: Double = 20

    @Published var sketchOpMode: SketchOpMode = .extrude

    // MARK: - Editing an existing extrusion (ROADMAP.md Phase 6e)

    /// The extrusion being edited: shows a drag arrow in the view and a
    /// distance/direction editor in the inspector. May be a tip/staged body
    /// or the cutter/joiner of a Join/Cut, which is otherwise hidden.
    @Published var selectedExtrudeID: NodeID?
    /// Typed-distance field's text value, seeded from the selected extrusion.
    @Published var extrudeEditDistance: Double = 10
    @Published var extrudeDistance: Double = 10
    @Published var revolveAngle: Double = 360
    /// Which way an extrude leaves its sketch plane. Only ever `.positive`
    /// before ROADMAP.md Phase 6b, where it became load-bearing: a sketch on
    /// a face extrudes along that face's *outward* normal, so `.positive`
    /// adds a boss and `.negative` drives into the material -- which is what
    /// makes a cut possible at all.
    @Published var extrudeDirection: ExtrudeDirection = .positive
    /// What the extruded solid should *become* (ROADMAP.md Phase 6b).
    /// Choosing `.cut` flips the direction to point into the material, since
    /// that's what "cut" means every time; the user can still override it
    /// afterward for the unusual case.
    @Published var extrudeResult: ExtrudeResult = .newBody {
        didSet {
            guard extrudeResult != oldValue else { return }
            extrudeDirection = (extrudeResult == .cut) ? .negative : .positive
        }
    }

    @Published var filletChamferKind: FilletChamferKind = .fillet
    @Published var filletChamferValue: Double = 3
    @Published var edgeSelectionMode: EdgeSelectionMode = .all
    /// The 3D point (an edge polyline midpoint, see `handlePick`) behind the
    /// most recent edge tap while `edgeSelectionMode == .tapToSelect` --
    /// becomes a `JunctionRef.selection(_:filter: .nearPoint(...))` on
    /// `applyFilletOrChamfer()`, exactly the mechanism `JunctionRef.nearPoint`'s
    /// own doc comment describes (cad-app-design.md SS3.4).
    @Published var pickedEdgePoint: Point3?

    // MARK: - Phase 4: sketching (+ Phase 5 dimensioning/re-edit)

    @Published var toolMode: ToolMode = .none
    @Published var sketchErrorMessage: String?
    @Published var sketchPolylines: [[SIMD3<Float>]] = []
    @Published var sketchDimensionLabels: [SketchDimensionLabel] = []
    /// ROADMAP.md Phase 5d: real dimension lines -- outward arrowheads
    /// inline with each entity itself, alongside the plain strokes in
    /// `sketchPolylines` -- see `dimensionLines(sketch:solved:datum:)`.
    @Published var sketchDimensionLines: [[SIMD3<Float>]] = []
    /// The active sketch's currently *selected* region, world-space, drawn
    /// as a highlight so it's obvious which face an extrude would consume
    /// (ROADMAP.md Phase 6a) -- `nil` when nothing is selected. Phase 5c's
    /// `sketchProfileOutline` was the sketch's one and only region; this is
    /// whichever of possibly several the user tapped inside.
    @Published var selectedRegionOutline: [SIMD3<Float>]?
    /// Which region an extrude/revolve would build its face from -- set by
    /// tapping inside a closed region (`selectRegion(containing:)`), cleared
    /// whenever the sketch stops having a region there. This, being non-nil,
    /// is what un-ghosts the sidebar's Extrude/Revolve tool.
    @Published private(set) var selectedRegion: SketchRegionRef?
    /// How many closed regions the active sketch currently has -- drives the
    /// sidebar's "tap a region to select it" hint, so the user can tell
    /// "nothing selected yet" from "this sketch has no closed region at all."
    @Published private(set) var regionCount = 0
    @Published var selectedSketchEntity: SketchEntityID? {
        didSet { if selectedSketchEntity != oldValue { refreshSelectedEntityOutline() } }
    }
    /// The selected line/circle/arc drawn as a highlight, same renderer
    /// path as `selectedRegionOutline` (only one of the two is ever set).
    @Published var selectedEntityOutline: [SIMD3<Float>]?
    /// Whether anything in the sketch is selected -- what Delete and Move act on.
    var hasSketchSelection: Bool { selectedSketchEntity != nil || selectedRegion != nil }
    /// What is selected, for the inspector's one-line description.
    var sketchSelectionDescription: String? {
        if let id = selectedSketchEntity, let entity = activeSketch?.entities[id] {
            switch entity {
            case .line: return "Line"
            case .circle: return "Circle"
            case .arc: return "Arc"
            }
        }
        if selectedRegion != nil {
            return selectedRegionEntityIDs.count == 1 ? "Shape (1 edge)" : "Shape (\(selectedRegionEntityIDs.count) edges)"
        }
        return nil
    }
    @Published var dimensionValue: Double = 0
    /// A small highlight ring at whatever existing point a drag-in-progress
    /// is currently close enough to snap to on release (ROADMAP.md Phase
    /// 5e) -- `nil` outside an active point drag or when nothing's in
    /// range. See `nearestOtherSolvedPoint`.
    @Published var sketchSnapHighlight: [SIMD3<Float>]?

    /// A planar face of the current tip, picked in the viewport while no
    /// sketch is open (ROADMAP.md Phase 6b) -- what "Sketch on Face" seats
    /// the next sketch on. Only the *tip* is offered: a staged body is drawn
    /// alongside it but isn't what the timeline is building on, and its face
    /// IDs are shifted above `pickableFaceIndexLimit` precisely so a tap on
    /// one can be told apart here (same reasoning as the edge limit that
    /// keeps fillets off staged bodies).
    struct FaceSelection: Equatable {
        let node: NodeID
        let faceIndex: Int
        /// The face's centroid and outward normal, as resolved right now --
        /// copied into the sketch's `FaceRef` when the sketch starts, and
        /// re-resolved from there on every later evaluation.
        let point: Point3
        let normal: Vector3
    }

    @Published private(set) var selectedFace: FaceSelection?
    /// Why the last face tap didn't produce a usable sketch plane, if it
    /// didn't -- so the sidebar can say "that face is curved" rather than
    /// leaving the button mysteriously greyed out.
    @Published private(set) var faceSelectionProblem: String?

    private var currentShape: Shape?
    /// Every node's shape from the last evaluation (ROADMAP.md Phase 6b) --
    /// what a face pick queries for its plane, and what re-seats a
    /// face-sketched plane when its sketch is re-opened for editing. Kept
    /// alongside `currentShape` (still the single tip shape export and
    /// fillet/chamfer act on) rather than replacing it: this is a lookup
    /// table, not a statement about which body is "the" body.
    private var evaluatedShapes: [NodeID: Shape] = [:]
    /// Every shape currently *drawn* (the tip plus any staged bodies,
    /// ROADMAP.md Phase 6a) -- what an adaptive-deflection camera change
    /// re-tessellates, so zooming doesn't silently drop the staged bodies
    /// back out of the view. `currentShape` stays the single tip shape that
    /// export and fillet/chamfer act on.
    private var displayedShapes: [Shape] = []
    /// Exclusive upper bound of the *tip's* edge indices within the merged
    /// display geometry (ROADMAP.md Phase 6a) -- anything at or above this
    /// came from a staged body, whose edges are drawn but must never be fed
    /// to a fillet/chamfer on the tip. See `merged(_:)`/`handlePick`.
    private var pickableEdgeIndexLimit = 0
    /// The same bound at the face level (ROADMAP.md Phase 6b) -- see
    /// `FaceSelection`.
    private var pickableFaceIndexLimit = 0
    /// Which node each drawn body is, and which merged face/edge indices
    /// belong to it (ROADMAP.md Phase 6i) -- what lets a tap pick a *body*.
    private struct BodyRange {
        let nodeID: NodeID
        let faces: Range<Int>
        let edges: Range<Int>
    }
    private var bodyRanges: [BodyRange] = []
    private var displayedBodyIDs: [NodeID] = []
    private let evaluator = Evaluator()
    private let history: DocumentHistory

    private var activeSketch: Sketch?
    private var solvedSketch: SolvedSketch?
    /// Where a draw stroke begins *after* snapping to an existing point.
    private var strokeStart: Point2?
    /// Where the finger actually went down -- tap-vs-drag is judged against
    /// this, not the snapped start, which can be a long way from the touch.
    private var strokeRawStart: Point2?
    /// Which existing points the current stroke's start/end snapped onto.
    private var strokeStartSnap: SketchPointID?
    private var strokeEndSnap: SketchPointID?

    /// How many sketch-plane millimetres one screen point covers right now.
    /// Reported by `MetalView` on every touch/tap, so snap and hit radii can
    /// be a fixed *finger-sized* distance on screen whatever the zoom --
    /// the fixed millimetre radii were a few pixels wide on a phone.
    var sketchPlaneUnitsPerPoint: Double = 0.3
    /// Snap / hit radius in sketch-plane mm: ~14pt on screen, never tighter
    /// than the old fixed radii.
    var snapRadius: Double { max(SketchInference.defaultSnapRadius, 14 * sketchPlaneUnitsPerPoint) }
    private var selectionRadius: Double { max(Self.entitySelectionRadius, 10 * sketchPlaneUnitsPerPoint) }

    /// Entities bounding the selected region, and its segments -- what
    /// Delete removes and what a drag-from-inside hit-tests against.
    private var selectedRegionEntityIDs: Set<SketchEntityID> = []
    private var selectedRegionSegments: [ProfileSegment]?

    /// A move of the current selection in flight (drag from its body).
    private struct SelectionMove {
        let start: Point2
        let originals: [SketchPointID: Point2]
        let regionOutline: [SIMD3<Float>]?
        let entityOutline: [SIMD3<Float>]?
        var delta = Point2.zero
    }
    private var selectionMove: SelectionMove?

    // MARK: - Phase 5e: dragging an existing sketch point

    private var draggedPointID: SketchPointID?
    /// The dragged point's solved position at grab time -- distance from
    /// this, not from the touch's own start, is what triggers unsnap
    /// (`unsnapDragThreshold`), since a grab can land slightly off the
    /// point itself.
    private var dragStartPosition: Point2?
    private var didUnsnapCurrentDrag = false
    /// Which existing point a drag-in-progress is close enough to that
    /// releasing right now would snap to it -- drives `sketchSnapHighlight`
    /// and, unchanged, whatever `commitPointDrag` finds at release.
    private var snapCandidatePointID: SketchPointID? {
        didSet { updateSnapHighlight() }
    }

    // MARK: - Phase 5g/5i: dragging a dimension's placement

    /// Where each line entity's dimension currently sits relative to its own
    /// line -- absent is the inline, centred default (`DimensionPlacement
    /// .inline`); session-scoped (not part of `Document`), but survives
    /// re-opening the same sketch later in the same app run since entity IDs
    /// are stable and this is never explicitly cleared between sessions.
    private var dimensionPlacements: [SketchEntityID: DimensionPlacement] = [:]
    private var draggedDimensionEntityID: SketchEntityID?

    /// Every sketch the user has ever finished, whether or not it's been
    /// extruded/revolved yet -- folded into `Document.sketches` by
    /// `makeDocument`, same side table `Document` itself already has
    /// (SS3.1).
    private var sketches: [SketchID: Sketch] = [:]

    /// Finished sketches not yet referenced by any extrude/revolve
    /// (`finishedSketches`'s backing order) -- a sketch is appended here by
    /// `finishSketch()` and removed by `extrudeActiveSketch`/
    /// `revolveActiveSketch`/`deleteProfile`. Kept separate from `sketches`
    /// because dictionary
    /// iteration order is meaningless; this is what gives the "Profiles"
    /// list a stable, creation-time order without any `CadKernel` change.
    private var unconsumedSketchOrder: [SketchID] = []

    /// Set by `editSketchFeature`/`editProfile`: which existing feature/
    /// staged-body node (and its `SketchID`) `finishSketch()` should update
    /// in place rather than append as new. `SketchID` is tracked separately
    /// since a brand-new (not-yet-committed) sketch has no home node yet,
    /// and `editProfile` sets `editingSketchID` alone (a finished-but-unused
    /// profile has no feature node to preserve).
    private var editingNodeID: NodeID?
    private var editingSketchID: SketchID?

    /// Which existing dimension constraint (if any) currently represents a
    /// given entity's typed length/radius -- so re-typing a dimension
    /// updates that one constraint instead of accumulating a new one every
    /// time (SS7.5's "typed number," applied to sketches for the first time
    /// in Phase 5). Reset whenever a sketch session starts/ends.
    private var dimensionConstraints: [SketchEntityID: SketchConstraintID] = [:]

    /// Not `@Published` itself -- every path that changes `activeSketch`
    /// also changes `toolMode` (`beginSketch`/`cancelSketch`), which is,
    /// so SwiftUI still re-renders views reading this at the right times.
    var activeSketchIsPresent: Bool { activeSketch != nil }

    /// Whether the current sketch session is editing an already-committed
    /// feature (Phase 5) rather than building a brand-new one -- lets
    /// `ContentView` show "Update" instead of "Extrude"/"Revolve".
    var isEditingExistingSketch: Bool { editingNodeID != nil }

    /// Whether the active sketch sits on a body's face rather than a datum
    /// plane (ROADMAP.md Phase 6b) -- lets the sidebar label the extrude
    /// direction "Out/Into" (the face's own normal) instead of "Up/Down".
    var isSketchingOnAFace: Bool {
        guard let plane = activeSketch?.plane, case .face = plane else { return false }
        return true
    }

    /// The active sketch's plane in world space, for `MetalView`'s raw-touch
    /// unprojection (SS7.2), the grid/axes, and every world-space stroke --
    /// exposed as a plain `Datum` value so the input layer doesn't need to
    /// resolve a `SketchPlaneRef` itself.
    ///
    /// Resolved once per sketch session rather than computed on demand: for a
    /// face-seated sketch (ROADMAP.md Phase 6b) resolution is a kernel call
    /// over every face of the body, and this is read on every touch sample of
    /// a 240Hz Pencil stroke. Nothing can move the plane mid-session anyway
    /// -- the base body's own parameters aren't editable while a sketch is
    /// open on it.
    var sketchDatum: Datum? { activeSketchDatum }
    private var activeSketchDatum: Datum?

    /// The datum a sketch's 2D points are *drawn* against. Identical to what
    /// `Evaluator` uses for a datum-plane sketch; for a face-seated one it's
    /// the same plane lifted `faceSketchDrawOffset` mm along its own normal,
    /// which changes no local coordinate (see `Datum.offsetAlongNormal`) but
    /// keeps strokes, grid, dimensions, and the region highlight from
    /// z-fighting with the face triangles they sit exactly on top of.
    private func resolveSketchDatum(for plane: SketchPlaneRef) -> Datum? {
        let resolved = try? SketchPlaneResolver.datum(
            for: plane,
            datums: BuiltInDatum.all,
            shapeForNode: { [evaluatedShapes] node in
                guard let shape = evaluatedShapes[node] else { throw EvaluationError.missingNode(node) }
                return shape
            })
        guard let resolved else { return nil }
        guard case .face = plane else { return resolved }
        return resolved.offsetAlongNormal(by: SketchPlaneResolver.faceSketchDrawOffset)
    }

    /// Every `Sketch.points` entry's current position (solved when
    /// available, else the raw stored position), for `MetalView.Coordinator`'s
    /// grab-a-point hit-test (ROADMAP.md Phase 5e) -- plain computed, same
    /// as `sketchDatum` above, since it only needs to be current at the
    /// moment `updateUIView` reads it, not drive its own view updates.
    var activeSketchPointPositions: [SketchPointID: Point2] {
        solvedSketch?.points ?? activeSketch?.points ?? [:]
    }

    /// Every line entity's *current* (possibly offset, ROADMAP.md Phase 5g)
    /// dimension-line endpoints, for `MetalView.Coordinator`'s grab-a-
    /// dimension hit-test -- same plain-computed shape as
    /// `activeSketchPointPositions` above.
    var activeDimensionLinePositions: [SketchEntityID: DimensionLineSegment] {
        guard let sketch = activeSketch, let solved = solvedSketch else { return [:] }
        var result: [SketchEntityID: DimensionLineSegment] = [:]
        for (id, entity) in sketch.entities {
            guard case .line(let p1, let p2) = entity,
                  let a = solved.points[p1], let b = solved.points[p2] else { continue }
            let placement = dimensionPlacements[id] ?? .inline
            guard placement.perpendicular != 0 else {
                result[id] = DimensionLineSegment(a: a, b: b)
                continue
            }
            guard let (offA, offB) = Self.lineOffsetEndpoints(a: a, b: b, offset: placement.perpendicular) else { continue }
            result[id] = DimensionLineSegment(a: offA, b: offB)
        }
        return result
    }

    /// Deflection driving both `mesh` and `edges`, adapted to camera
    /// distance (cad-app-design.md SS6.2 "adaptive deflection") by
    /// `updateAdaptiveTessellation`. Starts at Phase 1/2's fixed 0.1mm.
    private var currentDeflection: Double = 0.1
    private var isRetessellating = false

    private static let autosaveURL = FileManager.default
        .urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Autosave.icad")

    private static let tapVsDragThreshold: Double = 1.0 // mm, sketch-plane
    /// Not `private` -- `MetalView.Coordinator`'s grab-a-point hit-test
    /// (ROADMAP.md Phase 5e) reuses this same radius, for consistency with
    /// how precise a tap already needs to be to select an entity.
    static let entitySelectionRadius: Double = 3.0 // mm, sketch-plane
    /// ROADMAP.md Phase 5e: how far a dragged point must move from its grab
    /// position before an existing `.coincident` snap constraint on it gets
    /// removed -- "if I pull after the snap, we unsnap." A bit more than
    /// touch-jitter noise so an accidental micro-movement doesn't unsnap.
    private static let unsnapDragThreshold: Double = 1.5 // mm, sketch-plane

    /// ROADMAP.md Phase 5d: real CAD-style dimension lines (arrowheads
    /// inline with the entity itself) instead of a bare floating number --
    /// size/spread of the arrowhead chevrons drawn at each end.
    private static let arrowLength: Double = 2.5 // mm, sketch-plane
    private static let arrowHalfAngleRadians: Double = 20 * .pi / 180
    /// Half-height of the perpendicular terminator bar closing each end of a
    /// dimension line -- the `|` in `|<---28.8--->|`.
    private static let dimensionTickHalfLength: Double = 2.0 // mm, sketch-plane

    init() {
        // Every stored property must be set before `self` can be used --
        // including *reading back* a property already assigned earlier in
        // this initializer, since Swift only unlocks full `self` access once
        // every stored property (here, `history` is the last one) has a
        // value. Hence building everything from local `let`s first, the same
        // pattern every prior phase's `init()` has used.
        let initialFeatures: [FeatureStep]
        let initialSketches: [SketchID: Sketch]
        let initialStagedBodies: [FeatureStep]
        let initialConsumedBodies: [FeatureStep]
        let initialMeasurements: [MeasurementID: ModelMeasurement]

        if let restoredDocument = Self.loadAutosaveDocument() {
            let linearized = FeatureTimeline.linearize(restoredDocument)
            let offChain = Self.nodesOffTheChain(in: restoredDocument, chain: Set(linearized.map(\.nodeID)))
            initialFeatures = linearized
            initialSketches = restoredDocument.sketches
            initialStagedBodies = offChain.staged
            initialConsumedBodies = offChain.consumed
            initialMeasurements = restoredDocument.measurements
        } else {
            initialMeasurements = [:]
            initialFeatures = []
            initialSketches = [:]
            initialStagedBodies = []
            initialConsumedBodies = []
        }

        let seedDocument = Self.makeDocument(
            features: initialFeatures, sketches: initialSketches, stagedBodies: initialStagedBodies,
            consumedBodies: initialConsumedBodies, displayNodeID: initialFeatures.last?.nodeID,
            measurements: initialMeasurements
        )

        self.features = initialFeatures
        self.sketches = initialSketches
        self.stagedBodies = initialStagedBodies
        self.consumedBodies = initialConsumedBodies
        self.measurements = initialMeasurements
        self.unconsumedSketchOrder = Self.unusedSketchIDs(
            in: initialSketches, usedBy: initialFeatures + initialStagedBodies + initialConsumedBodies)
        self.history = DocumentHistory(initial: seedDocument)

        evaluateAndAutosave()
    }

    /// The canonical document `DocumentHistory`/autosave track -- always
    /// rooted at the tip (`features.last`), never a staged body (see
    /// `previewingStagedBodyID`'s doc comment for why preview stays out of
    /// this).
    private var document: Document {
        Self.makeDocument(
            features: features, sketches: sketches, stagedBodies: stagedBodies,
            consumedBodies: consumedBodies, displayNodeID: features.last?.nodeID,
            measurements: measurements)
    }

    private static func makeDocument(
        features: [FeatureStep], sketches: [SketchID: Sketch],
        stagedBodies: [FeatureStep], consumedBodies: [FeatureStep], displayNodeID: NodeID?,
        measurements: [MeasurementID: ModelMeasurement] = [:]
    ) -> Document {
        var doc = Document()
        doc.sketches = sketches
        doc.measurements = measurements
        for step in features + stagedBodies + consumedBodies {
            doc.nodes[step.nodeID] = Node(id: step.nodeID, operation: step.operation)
        }
        doc.roots = displayNodeID.map { [$0] } ?? []
        return doc
    }

    /// Call after any structural edit (append/delete/convert/combine, or a
    /// typed-field change to an existing feature's params). Commits one
    /// undo entry -- cad-app-design.md SS10's drag-coalescing is about
    /// gesture-driven params (sketch dragging), handled separately; a
    /// feature-list edit's own commit is already the right undo granularity.
    func reevaluate() {
        history.commit(document)
        canUndo = history.canUndo
        canRedo = history.canRedo
        previewingStagedBodyID = nil // any structural edit drops back to the normal display
        evaluateAndAutosave()
    }

    /// Empties the document -- every feature, staged body and finished
    /// profile -- as one undo step, so a mis-tap on Clear is recoverable.
    /// The document is autosaved and restored on launch, so without this
    /// there was no way back to a blank canvas.
    func clearDocument() {
        resetSketchSession()
        features = []
        stagedBodies = []
        consumedBodies = []
        measurements = [:]
        measureFirst = nil
        sketches = [:]
        unconsumedSketchOrder = []
        dimensionPlacements = [:]
        selectedExtrudeID = nil
        pickedEdgePoint = nil
        selectionLabel = nil
        clearFaceSelection()
        reevaluate()
    }

    func undo() {
        guard history.canUndo else { return }
        history.undo()
        syncFieldsFromHistory()
        canUndo = history.canUndo
        canRedo = history.canRedo
        evaluateAndAutosave()
    }

    func redo() {
        guard history.canRedo else { return }
        history.redo()
        syncFieldsFromHistory()
        canUndo = history.canUndo
        canRedo = history.canRedo
        evaluateAndAutosave()
    }

    private func syncFieldsFromHistory() {
        let doc = history.current
        let linearized = FeatureTimeline.linearize(doc)
        let offChain = Self.nodesOffTheChain(in: doc, chain: Set(linearized.map(\.nodeID)))
        features = linearized
        sketches = doc.sketches
        stagedBodies = offChain.staged
        consumedBodies = offChain.consumed
        measurements = doc.measurements
        unconsumedSketchOrder = Self.unusedSketchIDs(
            in: sketches, usedBy: features + stagedBodies + consumedBodies)
        previewingStagedBodyID = nil
        selectedSketchEntity = nil
        clearFaceSelection()
    }

    /// Splits the nodes that aren't part of the displayed timeline into the
    /// two kinds that exist:
    ///
    /// - **staged** -- referenced by nothing. A body the user has added but
    ///   not yet decided what to do with. Phase 5 assumed at most one;
    ///   ROADMAP.md Phase 6a allows several.
    /// - **consumed** -- referenced by something (in practice a boolean's
    ///   `tool`). Invisible to the user, but it has to stay in the document
    ///   or the boolean that consumed it can't evaluate. See
    ///   `consumedBodies`.
    ///
    /// Both are ordered by node ID so the sidebar doesn't reshuffle on every
    /// rebuild (`Document.nodes` is a dictionary; its iteration order is
    /// meaningless).
    ///
    /// Classification deliberately uses `Operation.referencedNodeIDs`, not
    /// `Document.dependencies(of:)`: a body whose *face* another sketch sits
    /// on (Phase 6b) has not been consumed by anything and must keep its own
    /// place in the timeline.
    private static func nodesOffTheChain(in document: Document, chain: Set<NodeID>)
        -> (staged: [FeatureStep], consumed: [FeatureStep]) {
        let referenced = Set(document.nodes.values.flatMap { $0.operation.referencedNodeIDs })
        let offChain = document.nodes
            .filter { !chain.contains($0.key) }
            .map { FeatureStep(nodeID: $0.key, operation: $0.value.operation) }
            .sorted { $0.nodeID.uuid.uuidString < $1.nodeID.uuid.uuidString }
        return (
            staged: offChain.filter { !referenced.contains($0.nodeID) },
            consumed: offChain.filter { referenced.contains($0.nodeID) }
        )
    }

    // MARK: - Phase 5b: profiles (finished sketches not yet extruded/revolved)

    /// A finished sketch surfaced in `ContentView`'s "Profiles" section,
    /// independent of whatever feature-timeline state exists -- the whole
    /// point of this rework is that finishing a sketch no longer forces an
    /// immediate extrude/revolve decision (ROADMAP.md Phase 5b).
    struct FinishedSketch: Identifiable {
        let sketchID: SketchID
        var id: SketchID { sketchID }
        let entityCount: Int
    }

    private static func referencedSketchID(_ operation: CadKernel.Operation) -> SketchID? {
        switch operation {
        case .extrude(let id, _, _, _): return id
        case .revolve(let id, _, _, _): return id
        default: return nil
        }
    }

    /// Every `SketchID` in `sketches` not referenced by any extrude/revolve
    /// operation in `steps` -- same "leftover once the referenced ones are
    /// excluded" idea as `nodesOffTheChain`, applied to sketches instead of
    /// nodes. `steps` must include consumed bodies as well: a sketch cut into
    /// the model is used, even though the body that used it is invisible.
    private static func unusedSketchIDs(
        in sketches: [SketchID: Sketch], usedBy steps: [FeatureStep]
    ) -> [SketchID] {
        let used = Set(steps.map(\.operation).compactMap(referencedSketchID))
        return sketches.keys.filter { !used.contains($0) }
    }

    /// Finished sketches not yet extruded/revolved, for the sidebar's
    /// secondary/fallback "Profiles" list (`editProfile`/`deleteProfile`) --
    /// `unconsumedSketchOrder` gives stable creation-time ordering;
    /// filtering against the currently-referenced set here is a belt-and-
    /// suspenders check, since `extrudeActiveSketch`/`revolveActiveSketch`
    /// already remove a profile from `unconsumedSketchOrder` the moment
    /// it's used.
    var finishedSketches: [FinishedSketch] {
        let used = Set((features + stagedBodies + consumedBodies).map(\.operation).compactMap(Self.referencedSketchID))
        return unconsumedSketchOrder
            .filter { !used.contains($0) }
            .compactMap { id in sketches[id].map { FinishedSketch(sketchID: id, entityCount: $0.entities.count) } }
    }

    /// Bumped on every evaluation request. An evaluation or tessellation
    /// that finishes after a newer request has started is stale -- applying
    /// it would repaint geometry the document no longer contains (Clear, or
    /// deleting the last feature, while a tessellation was in flight).
    private var displayGeneration = 0

    private func evaluateAndAutosave() {
        displayGeneration &+= 1
        let doc = history.current
        Self.autosave(doc)

        // ROADMAP.md Phase 6a: the tip *and* every staged body are drawn, not
        // just the tip. Extruding two regions of one sketch to two depths --
        // the whole point of region selection -- leaves the second body
        // staged, and a body you can't see isn't much of a result. They're
        // still separate shapes (no boolean has been chosen yet); this only
        // draws them together.
        let displayIDs = (features.last.map { [$0.nodeID] } ?? []) + stagedBodies.map(\.nodeID)
        guard !displayIDs.isEmpty else {
            currentShape = nil
            // Without these, the next camera move's adaptive re-tessellation
            // (`updateAdaptiveTessellation`) re-draws the old bodies from
            // `displayedShapes`, and face picks still resolve against them.
            displayedShapes = []
            displayedBodyIDs = []
            bodyRanges = []
            evaluatedShapes = [:]
            pickableEdgeIndexLimit = 0
            pickableFaceIndexLimit = 0
            mesh = nil
            edges = nil
            evaluationErrors = [:]
            evaluationDiagnostics = [:]
            return
        }
        // The *saved* document stays rooted at the tip alone -- that's what
        // `FeatureTimeline.linearize` and `findOrphanNodes` read to tell the
        // chain from the staged leftovers. Evaluation, though, only walks
        // out from `roots` (`Evaluator.evaluate`), so a staged body rooted
        // nowhere never gets evaluated and never produces a shape to draw.
        // Hence a display-only copy with every drawn body as a root.
        var displayDocument = doc
        displayDocument.roots = displayIDs
        runEvaluation(on: displayDocument, displaying: displayIDs, exportNodeID: features.last?.nodeID)
    }

    /// Shared by the normal (autosaved) path and `togglePreviewStagedBody`'s
    /// scoped, non-autosaved single-body preview. `displayNodeIDs` are drawn
    /// together as one mesh; `exportNodeID` is the single shape STEP/STL
    /// export and fillet/chamfer act on (always the tip on the normal path)
    /// -- those operate on one solid, and a merged display mesh is a
    /// rendering convenience, never a real shape.
    private func runEvaluation(on doc: Document, displaying displayNodeIDs: [NodeID], exportNodeID: NodeID?) {
        // Evaluation runs off the main thread (SS4.6) via actor isolation;
        // the last-good mesh stays on screen (SS8.1) until this lands.
        let evaluator = evaluator
        displayGeneration &+= 1
        let generation = displayGeneration
        Task {
            let result = await evaluator.evaluate(doc)
            guard generation == self.displayGeneration else { return } // superseded
            self.evaluationErrors = result.shapes.compactMapValues {
                if case .failure(let error) = $0 { return "\(error)" }
                return nil
            }
            self.evaluationDiagnostics = result.diagnostics

            if let exportNodeID, case .success(let shape) = result.shapes[exportNodeID] {
                self.currentShape = shape
            }

            // ROADMAP.md Phase 6b: a face pick needs the *shape* behind the
            // picked face index to ask it for a plane, and re-opening a
            // face-seated sketch needs the shape its plane refers to, which
            // isn't necessarily the tip. Both read this.
            self.evaluatedShapes = result.shapes.compactMapValues { try? $0.get() }
            self.refreshFaceSelection()

            let drawn = displayNodeIDs.compactMap { id -> (NodeID, Shape)? in
                if case .success(let shape) = result.shapes[id] { return (id, shape) }
                return nil
            }
            let shapes = drawn.map(\.1)
            // Never lose the user's work (SS8.1): with nothing evaluable,
            // keep the last-good mesh on screen and surface the failure via
            // `evaluationErrors` instead of clearing the view.
            guard !shapes.isEmpty else { return }
            self.displayedShapes = shapes
            self.displayedBodyIDs = drawn.map(\.0)
            self.retessellate(shapes, deflection: self.currentDeflection)
        }
    }

    /// Tessellates `shape` (mesh + pulled edge polylines, same deflection)
    /// off the main thread and publishes the results. `Shape` is
    /// `@unchecked Sendable` (see its own doc comment) -- safe to hand into
    /// a detached task. Drops a request that arrives while one is already
    /// in flight rather than queuing it -- a mid-zoom camera can trigger
    /// several in a row, and the *next* significant distance change (still
    /// gated by `updateAdaptiveTessellation`'s 20% threshold) will catch the
    /// mesh up to wherever the camera ends up.
    /// `shapes` is the tip plus any staged bodies (ROADMAP.md Phase 6a);
    /// their meshes and edge polylines are concatenated into one drawable
    /// pair. The *first* shape is the one that owns the low face/edge ID
    /// range, so a pick that lands on it still resolves against the tip
    /// exactly as before; every later shape's IDs are shifted above it (see
    /// `merged`/`pickableEdgeIndexLimit`), which is what keeps a tap on a
    /// staged body from being mistaken for a tip edge in `handlePick`.
    private func retessellate(_ shapes: [Shape], deflection: Double) {
        guard !isRetessellating else { return }
        isRetessellating = true
        let generation = displayGeneration
        Task.detached(priority: .userInitiated) {
            let tessellated = shapes.compactMap { shape -> (Mesh, EdgePolylines)? in
                guard let mesh = try? shape.tessellated(deflection: deflection),
                      let edges = try? shape.edgePolylines(deflection: deflection) else { return nil }
                return (mesh, edges)
            }
            let merged = Self.merged(tessellated)
            await MainActor.run {
                self.isRetessellating = false
                guard generation == self.displayGeneration else {
                    // Stale: the document changed while this ran. Drop it, and
                    // redo the current shapes -- a request made meanwhile was
                    // turned away by `isRetessellating`.
                    if !self.displayedShapes.isEmpty {
                        self.retessellate(self.displayedShapes, deflection: self.currentDeflection)
                    }
                    return
                }
                guard let merged else { return }
                self.mesh = merged.mesh
                self.edges = merged.edges
                self.pickableEdgeIndexLimit = merged.pickableEdgeIndexLimit
                self.pickableFaceIndexLimit = merged.pickableFaceIndexLimit
                self.bodyRanges = merged.faceBounds.count == self.displayedBodyIDs.count
                    ? zip(self.displayedBodyIDs, zip(merged.faceBounds, merged.edgeBounds)).map {
                        BodyRange(nodeID: $0, faces: $1.0, edges: $1.1)
                    }
                    : []
            }
        }
    }

    /// Concatenates several tessellated shapes into one mesh + one edge set,
    /// renumbering face and edge IDs so they stay unique across shapes.
    /// Returns the exclusive upper bounds of the *first* shape's edge and
    /// face indices -- anything at or above them belongs to a staged body,
    /// which must not be offered as a fillet/chamfer target (Phase 6a) or as
    /// a sketch plane (Phase 6b) on the tip.
    nonisolated private static func merged(_ tessellated: [(mesh: Mesh, edges: EdgePolylines)])
        -> (mesh: Mesh, edges: EdgePolylines, pickableEdgeIndexLimit: Int, pickableFaceIndexLimit: Int,
            faceBounds: [Range<Int>], edgeBounds: [Range<Int>])? {
        guard !tessellated.isEmpty else { return nil }
        if tessellated.count == 1 {
            let only = tessellated[0]
            let limit = (only.edges.polylines.map(\.edgeIndex).max()).map { $0 + 1 } ?? 0
            let faceLimit = (only.mesh.faceIds.max()).map { Int($0) + 1 } ?? 0
            return (only.mesh, only.edges, limit, faceLimit, [0..<faceLimit], [0..<limit])
        }

        var vertices: [Float] = []
        var indices: [UInt32] = []
        var faceIds: [UInt32] = []
        var polylines: [EdgePolylines.Polyline] = []
        var vertexOffset: UInt32 = 0
        var faceIdOffset: UInt32 = 0
        var edgeIndexOffset = 0
        var pickableEdgeIndexLimit = 0
        var pickableFaceIndexLimit = 0
        var faceBounds: [Range<Int>] = []
        var edgeBounds: [Range<Int>] = []

        for (index, piece) in tessellated.enumerated() {
            vertices += piece.mesh.vertices
            indices += piece.mesh.indices.map { $0 + vertexOffset }
            faceIds += piece.mesh.faceIds.map { $0 + faceIdOffset }
            polylines += piece.edges.polylines.map {
                EdgePolylines.Polyline(points: $0.points, edgeIndex: $0.edgeIndex + edgeIndexOffset)
            }

            let faceStart = Int(faceIdOffset), edgeStart = edgeIndexOffset
            vertexOffset += UInt32(piece.mesh.vertexCount)
            faceIdOffset += (piece.mesh.faceIds.max() ?? 0) + 1
            edgeIndexOffset += (piece.edges.polylines.map(\.edgeIndex).max() ?? 0) + 1
            faceBounds.append(faceStart..<Int(faceIdOffset))
            edgeBounds.append(edgeStart..<edgeIndexOffset)
            if index == 0 {
                pickableEdgeIndexLimit = edgeIndexOffset
                pickableFaceIndexLimit = Int(faceIdOffset)
            }
        }

        return (
            Mesh(vertices: vertices, indices: indices, faceIds: faceIds),
            EdgePolylines(polylines: polylines),
            pickableEdgeIndexLimit,
            pickableFaceIndexLimit,
            faceBounds,
            edgeBounds
        )
    }

    /// Called from the renderer (via `Renderer.onDistanceChanged`, forwarded
    /// through `MetalView`) whenever the camera has moved enough to warrant
    /// a different deflection (cad-app-design.md SS6.2 "adaptive
    /// deflection"). Deflection scales with distance: zoomed out tolerates
    /// coarser (cheaper) triangulation, zoomed in needs finer. Clamped to a
    /// sane range and only actually re-tessellates on a >=20% relative
    /// change, so small camera nudges don't thrash the kernel.
    func updateAdaptiveTessellation(cameraDistance: Float) {
        let deflection = Double(min(max(cameraDistance * 0.0015, 0.02), 0.5))
        guard abs(deflection - currentDeflection) / currentDeflection > 0.2 else { return }
        currentDeflection = deflection
        guard !displayedShapes.isEmpty else { return }
        retessellate(displayedShapes, deflection: deflection)
    }

    // MARK: - Phase 5: add body / boolean

    /// Appends a fresh box/cylinder as the tip (if the timeline is empty) or
    /// as the staged secondary body (if a tip already exists) -- ready for
    /// `combineWithStagedBody(_:)`.
    func addPrimitive(_ kind: PrimitiveKind) {
        let operation: CadKernel.Operation
        switch kind {
        case .box:
            operation = .box(origin: .zero, size: newBoxSize, datum: BuiltInDatum.worldXY)
        case .cylinder:
            operation = .cylinder(base: .zero, axis: Vector3(x: 0, y: 0, z: 1), radius: newCylinderRadius, height: newCylinderHeight)
        }
        appendAsTipOrStaged(operation)
    }

    /// The first body in an empty document becomes the timeline tip; every
    /// later one is staged until the user says how to combine it. Phase 5
    /// allowed only one staged body at a time, so a second append replaced
    /// the first; ROADMAP.md Phase 6a appends instead, since extruding two
    /// sketch regions to two depths legitimately puts two bodies in flight.
    @discardableResult
    private func appendAsTipOrStaged(_ operation: CadKernel.Operation) -> NodeID {
        let step = FeatureStep(nodeID: NodeID(), operation: operation)
        if features.isEmpty {
            features = [step]
        } else {
            stagedBodies.append(step)
        }
        reevaluate()
        return step.nodeID
    }

    /// Only enabled (per `ContentView`) when a tip exists. Consumes that one
    /// staged body into a new boolean feature, leaving any others staged --
    /// ROADMAP.md Phase 6a: with several bodies in flight, combining is
    /// per-body rather than a single "the staged body" action.
    func combineWithStagedBody(_ body: FeatureStep, _ op: BooleanOp) {
        guard let tip = features.last, stagedBodies.contains(where: { $0.nodeID == body.nodeID }) else { return }
        features.append(FeatureStep(nodeID: NodeID(), operation: .boolean(op: op, target: tip.nodeID, tool: body.nodeID)))
        stagedBodies.removeAll { $0.nodeID == body.nodeID }
        // Moved, not dropped -- the boolean still points at this node, and a
        // document without it evaluates to `.missingNode`. See
        // `consumedBodies`.
        consumedBodies.append(body)
        reevaluate()
    }

    func discardStagedBody(_ body: FeatureStep) {
        stagedBodies.removeAll { $0.nodeID == body.nodeID }
        if previewingStagedBodyID == body.nodeID { previewingStagedBodyID = nil }
        reevaluate()
    }

    /// Looks at one staged body alone, without touching undo history or
    /// autosave (see `previewingStagedBodyID`'s doc comment) -- lets the user
    /// confirm what they're about to combine in before committing to it.
    /// Calling it for the body already being previewed goes back to the
    /// normal display.
    func togglePreviewStagedBody(_ body: FeatureStep) {
        guard stagedBodies.contains(where: { $0.nodeID == body.nodeID }) else { return }
        if previewingStagedBodyID == body.nodeID {
            previewingStagedBodyID = nil
            evaluateAndAutosave()
            return
        }
        previewingStagedBodyID = body.nodeID
        let previewDocument = Self.makeDocument(
            features: features, sketches: sketches, stagedBodies: stagedBodies,
            consumedBodies: consumedBodies, displayNodeID: body.nodeID
        )
        runEvaluation(on: previewDocument, displaying: [body.nodeID], exportNodeID: body.nodeID)
    }

    // MARK: - Phase 5: fillet/chamfer

    /// Appends a fillet/chamfer feature on the current tip, either over all
    /// its edges (today's Phase 1-4 behavior) or over the single edge last
    /// tapped in `.tapToSelect` mode (`handlePick`/`pickedEdgePoint`).
    func applyFilletOrChamfer() {
        guard let tip = features.last else { return }

        let junction: JunctionRef
        switch edgeSelectionMode {
        case .all:
            junction = .selection(node: tip.nodeID, filter: .all)
        case .tapToSelect:
            guard let pickedEdgePoint else { return }
            junction = .selection(node: tip.nodeID, filter: .nearPoint(pickedEdgePoint, tolerance: 1.0))
        }

        let operation: CadKernel.Operation
        switch filletChamferKind {
        case .fillet:
            operation = .fillet(junction: junction, radius: filletChamferValue)
        case .chamfer:
            operation = .chamfer(junction: junction, distance: filletChamferValue, angle: nil)
        }

        features.append(FeatureStep(nodeID: NodeID(), operation: operation))
        pickedEdgePoint = nil
        reevaluate()
    }

    /// SS8.1's one-tap fillet-failure fallback: "MakeChamfer is materially
    /// more robust than MakeFillet." Rewrites the given step's operation
    /// in place (same `JunctionRef`, radius reinterpreted as a chamfer
    /// distance) rather than appending a new node.
    func convertToChamfer(_ nodeID: NodeID) {
        guard let index = features.firstIndex(where: { $0.nodeID == nodeID }),
              case .fillet(let junction, let radius) = features[index].operation else { return }
        features[index].operation = .chamfer(junction: junction, distance: radius, angle: nil)
        reevaluate()
    }

    /// Only the last feature -- keeps this a stack, not general tree
    /// editing (matches "no general node deletion" scope decision).
    func deleteLastFeature() {
        guard let removed = features.popLast() else { return }
        // Deleting a boolean un-consumes whatever it merged in: the body
        // comes back as staged rather than being stranded in the document
        // with nothing referencing it and no way to see or discard it.
        if case .boolean(_, _, let tool) = removed.operation,
           let index = consumedBodies.firstIndex(where: { $0.nodeID == tool }) {
            stagedBodies.append(consumedBodies.remove(at: index))
        }
        reevaluate()
    }

    // MARK: - Phase 4/5: sketching

    /// Starts a new sketch on the world-XY plane. Any previous unfinished
    /// sketch (one the user never committed) is discarded.
    func beginSketch() {
        beginSketch(on: .datum(BuiltInDatum.worldXY))
    }

    /// True while the user is picking *where* to draw -- no sketch exists
    /// yet. The inspector offers the three world planes, and a tap on a flat
    /// face of the model selects that face instead.
    @Published var isChoosingSurface = false

    /// The Sketch tool. Drawing always starts from an explicit surface: a face
    /// that is already selected is used straight away (selecting it *was*
    /// the choice), otherwise the surface chooser opens. Before this, the
    /// only way to a new sketch was the world-XY button, and a sketch left
    /// open after an extrude swallowed every face tap, so drawing on top of an
    /// extrusion kept landing back on the original plane.
    func startSketchFlow() {
        guard activeSketch == nil else { return }
        if selectedFace != nil {
            beginSketchOnSelectedFace()
        } else {
            sketchErrorMessage = nil
            isChoosingSurface = true
        }
    }

    func cancelChoosingSurface() {
        isChoosingSurface = false
        clearFaceSelection()
    }

    func beginSketchOnPlane(_ datum: DatumID) {
        beginSketch(on: .datum(datum))
    }

    /// Starts a new sketch on the face last picked in the viewport
    /// (ROADMAP.md Phase 6b). The sketch stores a `FaceRef` -- the face's
    /// centroid and outward normal, not a face *index* -- so the plane is
    /// re-resolved against the body as it exists at each evaluation, and
    /// resizing the base body carries the sketch (and anything extruded from
    /// it) along with the face it was drawn on.
    func beginSketchOnSelectedFace() {
        guard let face = selectedFace else { return }
        beginSketch(on: .face(FaceRef(node: face.node, point: face.point, normal: face.normal)))
    }

    private func beginSketch(on plane: SketchPlaneRef) {
        guard let datum = resolveSketchDatum(for: plane) else {
            sketchErrorMessage = "Couldn't place a sketch on that face -- try picking it again."
            return
        }
        resetSketchSession()
        isChoosingSurface = false
        activeSketch = Sketch(plane: plane)
        activeSketchDatum = datum
        clearFaceSelection()
        sketchOpMode = .extrude
        // ROADMAP.md Phase 5c: land in Select, not an armed draw tool --
        // see the grid/axes and orbit freely before committing to drawing.
        toolMode = .none
        updateSketchRenderGeometry()
    }

    /// Re-opens an already-committed extrude/revolve feature's sketch for
    /// editing (Phase 5: "there's no good way to sketch something out and
    /// then resize it" -- this, plus dimensioning below, is the fix).
    /// Downstream features re-evaluate against the edited profile once
    /// `finishSketch()` re-commits, off the same memoized `Evaluator` cache
    /// as any other edit.
    func editSketchFeature(_ step: FeatureStep) {
        let sketchID: SketchID
        switch step.operation {
        case .extrude(let id, _, let distance, let direction):
            sketchID = id
            extrudeDistance = distance
            extrudeDirection = direction
            sketchOpMode = .extrude
        case .revolve(let id, _, _, let angle):
            sketchID = id
            revolveAngle = angle
            sketchOpMode = .revolve
        default:
            return // only sketch-based features are re-editable this phase
        }
        guard let sketch = sketches[sketchID],
              let datum = resolveSketchDatum(for: sketch.plane) else { return }

        resetSketchSession()
        activeSketch = sketch
        activeSketchDatum = datum
        clearFaceSelection()
        editingNodeID = step.nodeID
        editingSketchID = sketchID
        selectedSketchEntity = nil
        dimensionConstraints = [:]
        sketchErrorMessage = nil
        clearRegionSelection()
        toolMode = .none
        resolveActiveSketch()
    }

    /// Re-opens an already-finished-but-unattached profile (`finishedSketches`)
    /// for further editing -- symmetric to `editSketchFeature`, but there's
    /// no feature node to preserve, so `editingNodeID` stays nil (same as a
    /// brand-new sketch session): `finishSketch()` will just re-save the
    /// edited profile back into `sketches`, still unattached.
    func editProfile(_ sketchID: SketchID) {
        guard let sketch = sketches[sketchID],
              let datum = resolveSketchDatum(for: sketch.plane) else { return }
        resetSketchSession()
        activeSketch = sketch
        activeSketchDatum = datum
        clearFaceSelection()
        editingNodeID = nil
        editingSketchID = sketchID
        selectedSketchEntity = nil
        dimensionConstraints = [:]
        sketchErrorMessage = nil
        clearRegionSelection()
        toolMode = .none
        resolveActiveSketch()
    }

    func cancelSketch() {
        resetSketchSession()
    }

    /// Discards an unfinished sketch when the app leaves the foreground
    /// (Adam: closing the app mid-sketch should not resume with the old
    /// strokes still on screen). Finished profiles and the document itself
    /// are untouched -- they're already autosaved; only the draft goes.
    func discardUnfinishedSketch() {
        guard activeSketch != nil else { return }
        resetSketchSession()
    }

    /// The one place every piece of per-session sketch state is cleared.
    /// `cancelSketch`, `finishSketch`, and every `beginSketch` path all go
    /// through here -- before this, `beginSketch`/`cancelSketch` each reset
    /// their own overlapping subset, and the drag-in-progress state
    /// (`draggedPointID`, `draggedDimensionEntityID`, the snap candidate and
    /// its highlight) was in neither, so an interrupted drag could leak its
    /// highlight and grabbed target into the next sketch.
    private func resetSketchSession() {
        activeSketch = nil
        activeSketchDatum = nil
        solvedSketch = nil
        strokeStart = nil
        strokeRawStart = nil
        strokeStartSnap = nil
        strokeEndSnap = nil
        selectionMove = nil
        sketchErrorMessage = nil
        editingNodeID = nil
        editingSketchID = nil
        selectedSketchEntity = nil
        selectedEntityOutline = nil
        dimensionValue = 0
        dimensionConstraints = [:]
        draggedPointID = nil
        dragStartPosition = nil
        didUnsnapCurrentDrag = false
        snapCandidatePointID = nil
        sketchSnapHighlight = nil
        draggedDimensionEntityID = nil
        toolMode = .none
        pointDimensionMode = false
        dimensionFirstPoint = nil
        selectedPointDimension = nil
        sketchPolylines = []
        sketchDimensionLabels = []
        sketchDimensionLines = []
        clearRegionSelection()
        regionCount = 0
    }

    /// ROADMAP.md Phase 5c: tapping the already-active tool deselects it
    /// back to `.none` (Select) -- the fix for "I can't unselect a tool so
    /// I can't rotate it." Arming any real tool also dismisses the
    /// extrude/revolve region selection, since drawing more and
    /// deciding to extrude are two separate, non-overlapping steps now.
    func selectTool(_ mode: ToolMode) {
        guard activeSketch != nil else { return }
        toolMode = (toolMode == mode) ? .none : mode
        if toolMode != .none {
            pointDimensionMode = false
            dimensionFirstPoint = nil
            clearRegionSelection()
        }
    }

    /// Ends the active sketch session, saving it as a finished profile --
    /// ROADMAP.md Phase 5b: finishing a sketch no longer forces an
    /// immediate extrude/revolve decision. The one exception is re-editing
    /// an already-committed feature (`editingNodeID != nil`, set by
    /// `editSketchFeature`): that feature already made its extrude-vs-
    /// revolve choice, so re-finishing it re-applies that same choice
    /// rather than leaving it stranded as an unattached profile.
    func finishSketch() {
        guard let sketch = activeSketch, !sketch.entities.isEmpty else { return }
        let sketchID = editingSketchID ?? SketchID()
        sketches[sketchID] = sketch

        if let editingNodeID {
            applyExistingOperation(sketchID: sketchID, nodeID: editingNodeID)
        } else if !unconsumedSketchOrder.contains(sketchID) {
            unconsumedSketchOrder.append(sketchID)
        }

        cancelSketch()
        reevaluate() // still needed even when no *feature* changed -- the
                     // (possibly new) sketch is part of Document.sketches
                     // and must be autosaved/undo-tracked regardless.
    }

    private func applyExistingOperation(sketchID: SketchID, nodeID: NodeID) {
        let operation: CadKernel.Operation
        switch sketchOpMode {
        case .extrude:
            operation = .extrude(sketch: sketchID, region: selectedRegion, distance: extrudeDistance, direction: extrudeDirection)
        case .revolve:
            operation = .revolve(sketch: sketchID, region: selectedRegion, axis: .datum(BuiltInDatum.worldXY), angle: revolveAngle)
        }
        if let index = features.firstIndex(where: { $0.nodeID == nodeID }) {
            features[index].operation = operation
        } else if let index = stagedBodies.firstIndex(where: { $0.nodeID == nodeID }) {
            stagedBodies[index].operation = operation
        }
    }

    /// Discards an unattached profile entirely -- only reachable from the
    /// Profiles list, never while it's referenced by a feature (extruding/
    /// revolving already removes it from `unconsumedSketchOrder`).
    func deleteProfile(_ sketchID: SketchID) {
        sketches[sketchID] = nil
        unconsumedSketchOrder.removeAll { $0 == sketchID }
        reevaluate()
    }

    // MARK: - Phase 5c: contextual extrude/revolve from the active sketch

    /// Whether the sidebar's Extrude/Revolve tool is live (ROADMAP.md Phase
    /// 6a) -- it needs an active sketch with a *selected region*, and won't
    /// act on a re-edit of an already-committed feature (that keeps using
    /// the sidebar's "Update" path, which already made its
    /// extrude-vs-revolve choice). `ContentView` ghosts the tool on this.
    var canExtrudeSelectedRegion: Bool {
        activeSketch != nil && selectedRegion != nil && !isEditingExistingSketch
    }

    /// Extrudes the *selected region* of the sketch currently being
    /// drawn/dimensioned (ROADMAP.md Phase 6a, replacing Phase 5c's
    /// tap-the-area-in-the-viewport popup with a sidebar tool).
    ///
    /// Deliberately does **not** end the sketch: extruding one region and
    /// then another to a different depth is the whole point of region
    /// selection, and that only works if the sketch is still there to select
    /// the second region in. The sketch is committed to `sketches` on the
    /// first extrude and re-used by ID after that, so several regions of one
    /// sketch produce several bodies all referring back to the same sketch.
    /// "Finish Sketch" is what leaves sketch mode now.
    func extrudeSelectedRegion() {
        commitRegionOperation { sketchID, region in
            .extrude(sketch: sketchID, region: region, distance: extrudeDistance, direction: extrudeDirection)
        }
    }

    func revolveSelectedRegion() {
        commitRegionOperation { sketchID, region in
            .revolve(sketch: sketchID, region: region, axis: .datum(BuiltInDatum.worldXY), angle: revolveAngle)
        }
    }

    private func commitRegionOperation(
        _ makeOperation: (SketchID, SketchRegionRef) -> CadKernel.Operation
    ) {
        guard canExtrudeSelectedRegion,
              let sketch = activeSketch, !sketch.entities.isEmpty,
              let region = selectedRegion else { return }

        // Re-use the same `SketchID` across repeated extrudes of the same
        // active sketch, so region 2's body references the same sketch
        // region 1's does rather than silently duplicating it.
        let sketchID = editingSketchID ?? SketchID()
        editingSketchID = sketchID
        sketches[sketchID] = sketch
        unconsumedSketchOrder.removeAll { $0 == sketchID }

        // Deselect: the next extrude should be a deliberate "pick that face,
        // now this depth", not a second body from a still-armed selection.
        clearRegionSelection()

        let operation = makeOperation(sketchID, region)
        // ROADMAP.md Phase 6b: join/cut do the boolean in the same gesture.
        // With no tip to combine against there's nothing to join *to*, so it
        // falls back to a new body rather than failing silently.
        guard let booleanOp = extrudeResult.booleanOp, let tip = features.last else {
            let id = appendAsTipOrStaged(operation)
            if case .extrude = operation { selectExtrude(id) }
            finishSketchIfFullyUsed(sketchID)
            return
        }
        let body = FeatureStep(nodeID: NodeID(), operation: operation)
        consumedBodies.append(body)
        features.append(FeatureStep(
            nodeID: NodeID(), operation: .boolean(op: booleanOp, target: tip.nodeID, tool: body.nodeID)))
        reevaluate()
        if case .extrude = operation { selectExtrude(body.nodeID) }
        finishSketchIfFullyUsed(sketchID)
    }

    /// Leaves sketch mode once every closed region of the sketch has been
    /// extruded or revolved. The sketch used to stay open for good, and a
    /// sketch that's open ignores taps on the model's faces -- so after
    /// extruding a circle there was no way to pick the new top face to draw
    /// on. A sketch with regions still to do stays open, which is what lets
    /// several regions go to different depths (Phase 6a).
    private func finishSketchIfFullyUsed(_ sketchID: SketchID) {
        guard let sketch = activeSketch, let solved = solvedSketch,
              let regions = try? SketchProfileBuilder.buildRegions(sketch: sketch, solved: solved),
              !regions.isEmpty else { return }
        let seeds: [Point2] = (features + stagedBodies + consumedBodies).compactMap { step in
            switch step.operation {
            case .extrude(let id, let region, _, _), .revolve(let id, let region, _, _):
                return id == sketchID ? region?.seedPoint : nil
            default:
                return nil
            }
        }
        let remaining = regions.filter { region in
            !seeds.contains { SketchProfileBuilder.contains(point: $0, region: region) }
        }
        if remaining.isEmpty { finishSketch() }
    }



    // MARK: - Measurements (ROADMAP.md Phase 6j)

    @Published private(set) var measurements: [MeasurementID: ModelMeasurement] = [:]
    @Published var measureToolActive = false {
        didSet {
            if !measureToolActive { measureFirst = nil; measureMessage = nil }
            else { measureMessage = "Tap a flat face or an edge." }
        }
    }
    /// The first reference of a measurement in progress.
    @Published private(set) var measureFirst: MeasureRef?
    @Published private(set) var measureMessage: String?

    struct MeasureLine {
        let points: [SIMD3<Float>]
        /// 0 = fixed (same body), 1 = editable (between bodies), 2 = pending pick.
        let tag: UInt32
    }

    struct MeasureLabelGeometry: Equatable, Identifiable {
        let id: MeasurementID
        let anchor: SIMD3<Float>
        let text: String
        let editable: Bool
    }

    struct MeasurementRow: Identifiable {
        let id: MeasurementID
        let value: Double
        let editable: Bool
    }

    private var resolvedMeasurements: [(id: MeasurementID, measurement: ModelMeasurement, resolved: ResolvedMeasurement)] {
        let doc = document
        return measurements.values
            .sorted { $0.id.uuid.uuidString < $1.id.uuid.uuidString }
            .compactMap { m in
                guard doc.nodes[m.a.node] != nil, doc.nodes[m.b.node] != nil,
                      let r = MeasurementResolver.resolve(m, in: doc) else { return nil }
                return (m.id, m, r)
            }
    }

    var measurementRows: [MeasurementRow] {
        resolvedMeasurements.map { MeasurementRow(id: $0.id, value: $0.resolved.value, editable: !$0.resolved.isFixed) }
    }

    var measurementLabels: [MeasureLabelGeometry] {
        resolvedMeasurements.map { item in
            let r = item.resolved
            let mid = SIMD3<Float>(Float((r.start.x + r.end.x) / 2), Float((r.start.y + r.end.y) / 2), Float((r.start.z + r.end.z) / 2))
            return MeasureLabelGeometry(id: item.id, anchor: mid, text: String(format: "%.1f", r.value), editable: !r.isFixed)
        }
    }

    var measurementLines: [MeasureLine] {
        func f(_ p: Point3) -> SIMD3<Float> { SIMD3<Float>(Float(p.x), Float(p.y), Float(p.z)) }
        /// A small 3-axis cross marking a picked spot.
        func cross(_ p: Point3, _ size: Double) -> [[SIMD3<Float>]] {
            [[f(Point3(x: p.x - size, y: p.y, z: p.z)), f(Point3(x: p.x + size, y: p.y, z: p.z))],
             [f(Point3(x: p.x, y: p.y - size, z: p.z)), f(Point3(x: p.x, y: p.y + size, z: p.z))],
             [f(Point3(x: p.x, y: p.y, z: p.z - size)), f(Point3(x: p.x, y: p.y, z: p.z + size))]]
        }
        var lines: [MeasureLine] = []
        for item in resolvedMeasurements {
            let r = item.resolved, tag: UInt32 = r.isFixed ? 0 : 1
            lines.append(MeasureLine(points: [f(r.start), f(r.end)], tag: tag))
            // Arrowheads: two short strokes back from each end.
            let u = r.direction
            let helper = abs(u.x) < 0.9 ? Vector3(x: 1, y: 0, z: 0) : Vector3(x: 0, y: 1, z: 0)
            let side = u.cross(helper).normalized
            let size = min(max(r.value * 0.06, 0.8), 4)
            for (tip, sign) in [(r.start, 1.0), (r.end, -1.0)] {
                for s in [-1.0, 1.0] {
                    let back = Point3(
                        x: tip.x + (u.x * sign + side.x * s * 0.4) * size,
                        y: tip.y + (u.y * sign + side.y * s * 0.4) * size,
                        z: tip.z + (u.z * sign + side.z * s * 0.4) * size)
                    lines.append(MeasureLine(points: [f(tip), f(back)], tag: tag))
                }
            }
            // Extension lines from the picked spots, where they differ from the ends.
            let m = item.measurement
            let doc = document
            for (ref, end) in [(m.a, r.start), (m.b, r.end)] {
                let o = MeasurementResolver.worldPoint(ref, in: doc)
                if abs(o.x - end.x) + abs(o.y - end.y) + abs(o.z - end.z) > 1e-6 {
                    lines.append(MeasureLine(points: [f(o), f(end)], tag: tag))
                }
            }
        }
        if let first = measureFirst {
            let p = MeasurementResolver.worldPoint(first, in: document)
            for stroke in cross(p, 1.5) { lines.append(MeasureLine(points: stroke, tag: 2)) }
        }
        return lines
    }

    private func measurePick(_ pick: PickResult?) {
        guard let pick else { return }
        let ref: MeasureRef
        switch pick {
        case .face(let index):
            guard let range = bodyRanges.first(where: { $0.faces.contains(index) }),
                  let shape = evaluatedShapes[range.nodeID] else { return }
            guard let plane = try? shape.planarFace(at: index - range.faces.lowerBound) else {
                measureMessage = "That face is curved -- pick a flat face or an edge."
                return
            }
            ref = MeasureRef(node: range.nodeID, kind: .face, point: plane.origin, normal: plane.normal)
        case .edge(let index):
            guard let range = bodyRanges.first(where: { $0.edges.contains(index) }),
                  let polyline = edges?.polylines.first(where: { $0.edgeIndex == index }) else { return }
            ref = MeasureRef(node: range.nodeID, kind: .point, point: Self.midpoint(of: polyline))
        }
        guard let first = measureFirst else {
            measureFirst = ref
            measureMessage = "Now tap the second face or edge."
            return
        }
        let m = ModelMeasurement(a: first, b: ref)
        measurements[m.id] = m
        measureFirst = nil
        measureMessage = "Measurement added. Tap another face or edge to start the next."
        reevaluate()
    }

    func deleteMeasurement(_ id: MeasurementID) {
        guard measurements.removeValue(forKey: id) != nil else { return }
        reevaluate()
    }

    /// Edit a between-bodies measurement by moving the second body so it reads
    /// `value`. A fixed (same-body) measurement can't be edited.
    func setMeasurement(_ id: MeasurementID, to value: Double) {
        guard value.isFinite, let m = measurements[id],
              let edit = MeasurementResolver.edit(m, to: value, in: document) else { return }
        let target: MoveTarget
        if edit.body == features.last?.nodeID {
            target = .tip
        } else if stagedBodies.contains(where: { $0.nodeID == edit.body }) {
            target = .staged(edit.body)
        } else {
            measureMessage = "That body is already merged into another -- move the merged body instead."
            return
        }
        let saved = moveTarget
        moveTarget = target
        let current = moveOffset
        let applied = applyMoveOffset(Vector3(x: current.x + edit.delta.x, y: current.y + edit.delta.y, z: current.z + edit.delta.z))
        // Leave the Move tool's own selection alone unless it was this body.
        if saved != target { moveTarget = saved }
        guard applied else { return }
        reevaluate()
    }

    // MARK: - Moving a body (ROADMAP.md Phase 6i)

    /// What the Move tool is acting on. The tip is addressed as `.tip`, not by
    /// node ID, because moving it appends a new node and so changes the ID;
    /// a staged body's ID changes too, but `applyMoveOffset` re-points this.
    enum MoveTarget: Equatable {
        case tip
        case staged(NodeID)
    }

    @Published var moveToolActive = false {
        didSet { if !moveToolActive { moveTarget = nil } }
    }
    @Published private(set) var moveTarget: MoveTarget?
    private var lastMoveBounds: (min: SIMD3<Float>, max: SIMD3<Float>)?

    /// One drag arrow per world axis (0 = X, 1 = Y, 2 = Z), at the body's
    /// bounding-box face along that axis.
    struct MoveHandleGeometry: Equatable, Identifiable {
        let axis: Int
        let anchor: SIMD3<Float>
        let direction: SIMD3<Float>
        var id: Int { axis }
    }

    private var moveStep: FeatureStep? {
        switch moveTarget {
        case .tip: return features.last
        case .staged(let id): return stagedBodies.first { $0.nodeID == id }
        case nil: return nil
        }
    }

    var moveTargetDescription: String? {
        switch moveTarget {
        case .tip: return "Main body"
        case .staged: return "Staged body"
        case nil: return nil
        }
    }

    /// How far the selected body has been moved from where it was built.
    var moveOffset: Vector3 {
        if let step = moveStep, case .transform(_, let matrix) = step.operation,
           let t = matrix.pureTranslation { return t }
        return .zero
    }

    private func selectBodyToMove(_ pick: PickResult?) {
        guard let pick else { moveTarget = nil; selectionLabel = nil; return }
        let node: NodeID?
        switch pick {
        case .face(let index): node = bodyRanges.first { $0.faces.contains(index) }?.nodeID
        case .edge(let index): node = bodyRanges.first { $0.edges.contains(index) }?.nodeID
        }
        guard let node else { return }
        if node == features.last?.nodeID {
            moveTarget = .tip
        } else if stagedBodies.contains(where: { $0.nodeID == node }) {
            moveTarget = .staged(node)
        } else {
            return
        }
        selectionLabel = moveTargetDescription
    }

    var moveHandleGeometries: [MoveHandleGeometry] {
        guard moveToolActive, let target = moveTarget, let mesh else { return [] }
        let nodeID: NodeID?
        switch target {
        case .tip: nodeID = features.last?.nodeID
        case .staged(let id): nodeID = id
        }
        if let range = bodyRanges.first(where: { $0.nodeID == nodeID })?.faces {
            var lo = SIMD3<Float>(repeating: .infinity), hi = SIMD3<Float>(repeating: -.infinity)
            for v in 0..<mesh.vertexCount where range.contains(Int(mesh.faceIds[v])) {
                let p = SIMD3<Float>(mesh.vertices[v * 3], mesh.vertices[v * 3 + 1], mesh.vertices[v * 3 + 2])
                lo = simd_min(lo, p); hi = simd_max(hi, p)
            }
            if lo.x <= hi.x { lastMoveBounds = (lo, hi) }
        }
        guard let b = lastMoveBounds else { return [] }
        let centre = (b.min + b.max) / 2, half = (b.max - b.min) / 2
        return (0..<3).map { axis in
            var dir = SIMD3<Float>.zero
            dir[axis] = 1
            return MoveHandleGeometry(axis: axis, anchor: centre + dir * half[axis], direction: dir)
        }
    }

    /// Sets the selected body's absolute displacement. Updating an existing
    /// pure-translation transform in place (rather than stacking another)
    /// keeps repeated moves to one node.
    @discardableResult
    private func applyMoveOffset(_ offset: Vector3) -> Bool {
        let matrix = Matrix4.translation(dx: offset.x, dy: offset.y, dz: offset.z)
        switch moveTarget {
        case .tip:
            guard let last = features.last else { return false }
            if case .transform(let node, let m) = last.operation, let old = m.pureTranslation {
                rebaseMeasurements(onNode: last.nodeID, by: Vector3(x: offset.x - old.x, y: offset.y - old.y, z: offset.z - old.z))
                features[features.count - 1].operation = .transform(node: node, matrix: matrix)
            } else {
                features.append(FeatureStep(nodeID: NodeID(), operation: .transform(node: last.nodeID, matrix: matrix)))
            }
        case .staged(let id):
            guard let i = stagedBodies.firstIndex(where: { $0.nodeID == id }) else { return false }
            let step = stagedBodies[i]
            if case .transform(let node, let m) = step.operation, let old = m.pureTranslation {
                rebaseMeasurements(onNode: step.nodeID, by: Vector3(x: offset.x - old.x, y: offset.y - old.y, z: offset.z - old.z))
                stagedBodies[i].operation = .transform(node: node, matrix: matrix)
            } else {
                // The original node must stay in the document, now as the
                // transform's input (it classifies as "consumed" on reload).
                let moved = FeatureStep(nodeID: NodeID(), operation: .transform(node: id, matrix: matrix))
                consumedBodies.append(step)
                stagedBodies[i] = moved
                moveTarget = .staged(moved.nodeID)
            }
        case nil:
            return false
        }
        return true
    }

    /// A measurement reference is recorded in the coordinates of the node it was
    /// picked on. Editing that very node's translation in place moves those
    /// coordinates, so the references move with it -- otherwise the measurement
    /// would keep pointing at where the body *used* to be.
    private func rebaseMeasurements(onNode node: NodeID, by delta: Vector3) {
        guard delta.x != 0 || delta.y != 0 || delta.z != 0 else { return }
        func shifted(_ ref: MeasureRef) -> MeasureRef {
            guard ref.node == node else { return ref }
            var r = ref
            r.point = Point3(x: ref.point.x + delta.x, y: ref.point.y + delta.y, z: ref.point.z + delta.z)
            return r
        }
        for (id, m) in measurements {
            measurements[id] = ModelMeasurement(id: m.id, a: shifted(m.a), b: shifted(m.b))
        }
    }

    /// Typed offset -- one undo step.
    func setMoveOffset(_ offset: Vector3) {
        guard offset.x.isFinite, offset.y.isFinite, offset.z.isFinite, applyMoveOffset(offset) else { return }
        reevaluate()
    }

    func beginMoveDrag() { history.beginCoalescing() }

    func updateMoveDrag(axis: Int, value: Double) {
        var offset = moveOffset
        switch axis {
        case 0: offset.x = value
        case 1: offset.y = value
        default: offset.z = value
        }
        guard applyMoveOffset(offset) else { return }
        history.update(document)
        evaluateAndAutosave()
    }

    func endMoveDrag() {
        history.endCoalescing()
        canUndo = history.canUndo
        canRedo = history.canRedo
    }

    // MARK: - Extrusion editing (ROADMAP.md Phase 6e)

    /// Where an extrusion lives, for the list's label.
    struct ExtrusionRow: Identifiable {
        let step: FeatureStep
        let role: String
        var id: NodeID { step.nodeID }
    }

    /// Every extrusion in the document, including the ones a Join/Cut folded
    /// into a boolean and hid -- they have no row in the feature timeline.
    var extrusions: [ExtrusionRow] {
        func rows(_ steps: [FeatureStep], _ role: String) -> [ExtrusionRow] {
            steps.compactMap { step in
                if case .extrude = step.operation { return ExtrusionRow(step: step, role: role) }
                return nil
            }
        }
        return rows(features, "Body") + rows(stagedBodies, "Staged") + rows(consumedBodies, "Join / Cut tool")
    }

    var selectedExtrude: FeatureStep? {
        guard let selectedExtrudeID else { return nil }
        return extrusions.first { $0.id == selectedExtrudeID }?.step
    }

    /// Whether the selected extrusion's sketch sits on a body face -- picks
    /// the "Out/Into" vs "Up/Down" wording for its direction.
    var selectedExtrudeIsOnFace: Bool {
        guard let step = selectedExtrude, case .extrude(let sketchID, _, _, _) = step.operation,
              let plane = sketches[sketchID]?.plane, case .face = plane else { return false }
        return true
    }

    func selectExtrude(_ id: NodeID?) {
        selectedExtrudeID = id
        if let step = selectedExtrude, case .extrude(_, _, let distance, _) = step.operation {
            extrudeEditDistance = distance
        }
    }

    /// World-space anchor + unit axis of the selected extrusion's far end,
    /// where the drag arrow sits. Derived from the same sketch plane the
    /// evaluator extrudes from (local +Z of the datum, symmetric ending at
    /// +distance/2), so the arrow is on the geometry it controls.
    struct ExtrudeHandleGeometry: Equatable {
        let anchor: SIMD3<Float>
        let axis: SIMD3<Float>
        let symmetric: Bool
    }

    var extrudeHandleGeometry: ExtrudeHandleGeometry? {
        guard let step = selectedExtrude,
              case .extrude(let sketchID, let region, let distance, let direction) = step.operation,
              let sketch = sketches[sketchID],
              let datum = try? SketchPlaneResolver.datum(
                  for: sketch.plane, datums: BuiltInDatum.all,
                  shapeForNode: { [evaluatedShapes] node in
                      guard let shape = evaluatedShapes[node] else { throw EvaluationError.missingNode(node) }
                      return shape
                  })
        else { return nil }

        let local: Point2
        if let seed = region?.seedPoint {
            local = seed
        } else if !sketch.points.isEmpty {
            let all = sketch.points.values
            local = Point2(x: all.map(\.x).reduce(0, +) / Double(all.count),
                           y: all.map(\.y).reduce(0, +) / Double(all.count))
        } else {
            return nil
        }
        let sign: Double = direction == .negative ? -1 : 1
        let reach = distance * (direction == .symmetric ? 0.5 : 1) * sign
        let base = datum.worldPoint(from: local)
        let normal = datum.normal
        return ExtrudeHandleGeometry(
            anchor: SIMD3<Float>(Float(base.x + normal.x * reach), Float(base.y + normal.y * reach), Float(base.z + normal.z * reach)),
            axis: SIMD3<Float>(Float(normal.x * sign), Float(normal.y * sign), Float(normal.z * sign)),
            symmetric: direction == .symmetric)
    }

    /// Changes the selected extrusion in place; false if it isn't an extrusion.
    @discardableResult
    private func mutateSelectedExtrude(_ change: (inout Double, inout ExtrudeDirection) -> Void) -> Bool {
        guard let id = selectedExtrudeID else { return false }
        func apply(_ steps: inout [FeatureStep]) -> Bool {
            guard let i = steps.firstIndex(where: { $0.nodeID == id }),
                  case .extrude(let sketch, let region, var distance, var direction) = steps[i].operation else { return false }
            change(&distance, &direction)
            steps[i].operation = .extrude(sketch: sketch, region: region, distance: distance, direction: direction)
            return true
        }
        return apply(&features) || apply(&stagedBodies) || apply(&consumedBodies)
    }

    private static let minExtrudeDistance = 0.1

    /// Typed distance -- one undo step.
    func applyExtrudeDistance(_ distance: Double) {
        guard distance.isFinite else { return }
        let clamped = max(Self.minExtrudeDistance, distance)
        guard mutateSelectedExtrude({ d, _ in d = clamped }) else { return }
        extrudeEditDistance = clamped
        reevaluate()
    }

    func setSelectedExtrudeDirection(_ direction: ExtrudeDirection) {
        guard mutateSelectedExtrude({ _, dir in dir = direction }) else { return }
        reevaluate()
    }

    /// Dragging the arrow: many live updates, one undo step (the history's
    /// coalescing run), re-evaluated each frame without committing.
    func beginExtrudeHandleDrag() {
        history.beginCoalescing()
    }

    func updateExtrudeHandleDrag(distance: Double) {
        let clamped = max(Self.minExtrudeDistance, distance)
        guard mutateSelectedExtrude({ d, _ in d = clamped }) else { return }
        extrudeEditDistance = clamped
        history.update(document)
        evaluateAndAutosave()
    }

    func endExtrudeHandleDrag() {
        history.endCoalescing()
        canUndo = history.canUndo
        canRedo = history.canRedo
    }

    /// Starts a dimension drag from `ContentView`'s label overlay (ROADMAP.md
    /// Phase 5h) rather than a raw touch grab -- the label is a SwiftUI
    /// view sitting on top of `MetalView` and never receives raw touches at
    /// all, so dragging *it* needs its own entry point into the same
    /// `sketchTouchMoved`/`sketchTouchEnded` machinery `sketchTouchBegan`'s
    /// `.dimension` case already drives for a grab on the line itself.
    func beginDimensionDrag(for entityID: SketchEntityID) {
        draggedDimensionEntityID = entityID
    }

    /// Called from `MetalView`'s raw-touch plumbing (SS7.2) with a point
    /// already un-projected onto the sketch plane and expressed in the
    /// sketch's own local 2D coordinates (`Datum.localCoordinates(of:)`).
    /// `grabbedTarget` (ROADMAP.md Phase 5e, widened Phase 5g) is non-nil
    /// exactly when `MetalView.Coordinator`'s hit-test found an existing
    /// sketch point or dimension under this touch -- the only way this
    /// fires at all while `toolMode == .none`, since raw touches are
    /// otherwise only routed here while a draw tool is armed.
    func sketchTouchBegan(_ point: Point2, grabbedTarget: SketchGrabTarget?) {
        switch grabbedTarget {
        case .point(let pointID):
            if pointDimensionMode {
                pickDimensionPoint(pointID)
                return
            }
            draggedPointID = pointID
            dragStartPosition = activeSketchPointPositions[pointID]
            didUnsnapCurrentDrag = false
            return
        case .dimension(let entityID):
            draggedDimensionEntityID = entityID
            return
        case .selection:
            beginSelectionMove(at: point)
            return
        case nil:
            break
        }
        guard activeSketch != nil, toolMode != .none else { return }
        strokeRawStart = point
        let start = snapped(point)
        strokeStart = start.position
        strokeStartSnap = start.pointID
        updateLivePreview(current: point)
    }

    func sketchTouchMoved(_ point: Point2) {
        if selectionMove != nil {
            previewSelectionMove(to: point)
            return
        }
        if let draggedDimensionEntityID {
            updateDimensionPlacement(for: draggedDimensionEntityID, towardTouch: point)
            return
        }
        if let draggedPointID {
            if !didUnsnapCurrentDrag, let dragStartPosition,
               dragStartPosition.distance(to: point) > Self.unsnapDragThreshold {
                didUnsnapCurrentDrag = true
                if var sketch = activeSketch {
                    removeCoincidentConstraints(for: draggedPointID, in: &sketch)
                    activeSketch = sketch
                }
            }
            snapCandidatePointID = nearestOtherSolvedPoint(to: point, excluding: draggedPointID, within: SketchInference.defaultSnapRadius)
            updateDragPreviewGeometry(draggedPointID: draggedPointID, previewPosition: point)
            return
        }
        guard strokeStart != nil else { return }
        updateLivePreview(current: point)
    }

    /// Repositions a line entity's dimension by resolving the touch into the
    /// line's own frame (ROADMAP.md Phase 5g, widened Phase 5i): the
    /// perpendicular component moves the whole annotation off the geometry,
    /// the along-the-line component slides the number between the two
    /// arrowheads. The along component is clamped to the segment so the
    /// number can never be flung outside the dimension it belongs to. No
    /// solver involvement (dimension position doesn't affect geometry), so
    /// this can run every `touchMoved` frame at zero cost, unlike
    /// point-dragging's cheap-preview/real-solve split.
    private func updateDimensionPlacement(for entityID: SketchEntityID, towardTouch point: Point2) {
        guard let sketch = activeSketch, let solved = solvedSketch,
              case .line(let p1, let p2) = sketch.entities[entityID],
              let a = solved.points[p1], let b = solved.points[p2] else { return }
        let dx = b.x - a.x, dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        let len = lengthSquared.squareRoot()
        guard len > 1e-6 else { return }
        let ux = dx / len, uy = dy / len
        let nx = -uy, ny = ux
        let toTouchX = point.x - a.x, toTouchY = point.y - a.y
        dimensionPlacements[entityID] = DimensionPlacement(
            perpendicular: toTouchX * nx + toTouchY * ny,
            alongFraction: min(1, max(0, (toTouchX * ux + toTouchY * uy) / len)))
        updateSketchRenderGeometry()
    }

    /// A touch that barely moved is a tap, not a drag -- Phase 5 repurposes
    /// that (previously silently-discarded, see the old
    /// `start.distance(to: end) > 1e-6` guard) into "select the nearest
    /// existing entity for dimensioning" instead of drawing a new one.
    func sketchTouchEnded(_ point: Point2) {
        if selectionMove != nil {
            commitSelectionMove()
            return
        }
        if draggedDimensionEntityID != nil {
            // Nothing left to commit -- `updateDimensionPlacement` already
            // wrote the live value on every move.
            draggedDimensionEntityID = nil
            return
        }
        if let draggedPointID {
            commitPointDrag(draggedPointID: draggedPointID, finalPosition: point)
            self.draggedPointID = nil
            dragStartPosition = nil
            snapCandidatePointID = nil
            sketchSnapHighlight = nil
            return
        }

        defer {
            strokeStart = nil
            strokeRawStart = nil
            strokeStartSnap = nil
            strokeEndSnap = nil
            snapCandidatePointID = nil
        }
        guard let strokeStart, let strokeRawStart, var sketch = activeSketch, toolMode != .none else { return }

        guard strokeRawStart.distance(to: point) > Self.tapVsDragThreshold else {
            selectNearestEntity(near: point)
            updateSketchRenderGeometry()
            return
        }

        let end = snapped(point)
        strokeEndSnap = end.pointID
        let committed = commitEntity(into: &sketch, start: strokeStart, end: end.position)
        activeSketch = sketch
        resolveActiveSketch()
        // ROADMAP.md Phase 5c: one-shot tools -- drawing a shape returns to
        // Select automatically instead of staying armed to draw another.
        if committed {
            toolMode = .none
        }
    }

    func sketchTouchCancelled() {
        strokeStart = nil
        strokeRawStart = nil
        strokeStartSnap = nil
        strokeEndSnap = nil
        if selectionMove != nil {
            selectionMove = nil
            updateSketchRenderGeometry() // drop the preview, restore the highlight
            return
        }
        snapCandidatePointID = nil
        if draggedDimensionEntityID != nil {
            draggedDimensionEntityID = nil
            updateSketchRenderGeometry()
            return
        }
        if draggedPointID != nil {
            draggedPointID = nil
            dragStartPosition = nil
            snapCandidatePointID = nil
            sketchSnapHighlight = nil
            updateSketchRenderGeometry() // restore the last real (solved) geometry, discarding the drag preview
            return
        }
        updateSketchRenderGeometry()
    }

    private func updateSnapHighlight() {
        guard let snapCandidatePointID, let position = solvedSketch?.points[snapCandidatePointID],
              let datum = sketchDatum else {
            sketchSnapHighlight = nil
            return
        }
        sketchSnapHighlight = Self.circlePolyline(center: position, radius: 3).map { local in
            let world = datum.worldPoint(from: local)
            return SIMD3<Float>(Float(world.x), Float(world.y), Float(world.z))
        }
    }

    /// Nearest *other* solved point within `radius` -- shared by the live
    /// snap highlight (`sketchTouchMoved`) and the actual snap-on-release
    /// decision (`commitPointDrag`), both against the same rendered
    /// (solved) positions the user is actually looking at.
    private func nearestOtherSolvedPoint(to position: Point2, excluding pointID: SketchPointID, within radius: Double) -> SketchPointID? {
        guard let solvedSketch else { return nil }
        var best: (id: SketchPointID, distance: Double)?
        for (id, p) in solvedSketch.points where id != pointID {
            let d = position.distance(to: p)
            if d <= radius, best == nil || d < best!.distance {
                best = (id, d)
            }
        }
        return best?.id
    }

    /// Removes every `.coincident` constraint referencing `pointID` (as
    /// either side) -- the actual "unsnap" (ROADMAP.md Phase 5e). A
    /// structurally-shared point (e.g. a rectangle corner, one point ID
    /// referenced by two entities' endpoint fields directly) has no such
    /// constraint and is untouched by this -- dragging it just moves the
    /// joint, same as before this phase.
    private func removeCoincidentConstraints(for pointID: SketchPointID, in sketch: inout Sketch) {
        let toRemove = sketch.constraints.filter { _, constraint in
            guard case .coincident(let a, let b) = constraint else { return false }
            return a == .point(pointID) || b == .point(pointID)
        }.map(\.key)
        for id in toRemove {
            sketch.constraints.removeValue(forKey: id)
        }
    }

    /// Cheap, solve-free live preview while dragging an existing point --
    /// same "preview during the gesture, real solve only after" shape as
    /// `updateLivePreview` uses for drawing a brand-new entity. Copies the
    /// last real `solvedSketch` (mutating a copy needs no new `CadKernel`
    /// initializer -- `SolvedSketch.points` is already a mutable `var`)
    /// with just the dragged point's position overridden, and feeds that
    /// straight through the existing `committedPolylines`.
    private func updateDragPreviewGeometry(draggedPointID: SketchPointID, previewPosition: Point2) {
        updatePreviewGeometry(overrides: [draggedPointID: previewPosition])
    }

    /// Cheap preview of the sketch with some points temporarily elsewhere --
    /// a dragged point, or every point of a selection being moved.
    private func updatePreviewGeometry(overrides: [SketchPointID: Point2]) {
        guard let sketch = activeSketch, let datum = sketchDatum, var previewSolved = solvedSketch else { return }
        for (id, position) in overrides { previewSolved.points[id] = position }
        let localPolylines = Self.committedPolylines(sketch: sketch, solved: previewSolved)
        sketchPolylines = localPolylines.map { polyline in
            polyline.map { local in
                let world = datum.worldPoint(from: local)
                return SIMD3<Float>(Float(world.x), Float(world.y), Float(world.z))
            }
        }
    }

    /// Commits a point drag on release: writes the final position, snaps
    /// (adds a `.coincident` constraint, same idiom `SketchInference`
    /// already uses for snap-while-drawing) if another point is within
    /// range, then runs the real solve -- this is where a snapped
    /// connection actually pulls into place, and where a dragged rectangle
    /// corner's horizontal/vertical constraints reconcile the drag into
    /// whatever's still geometrically valid.
    private func commitPointDrag(draggedPointID: SketchPointID, finalPosition: Point2) {
        guard var sketch = activeSketch else { return }
        sketch.points[draggedPointID] = finalPosition
        if let targetID = nearestOtherSolvedPoint(to: finalPosition, excluding: draggedPointID, within: SketchInference.defaultSnapRadius) {
            sketch.addConstraint(.coincident(.point(draggedPointID), .point(targetID)))
        }
        activeSketch = sketch
        resolveActiveSketch()
    }

    /// `point`, pulled onto the nearest existing sketch point if one is within
    /// `snapRadius` (a finger-sized distance on screen). Points only --
    /// endpoints, corners and circle centres -- because a point is the one
    /// thing a `.coincident` constraint can actually hold.
    private func snapped(_ point: Point2) -> (position: Point2, pointID: SketchPointID?) {
        guard let solvedSketch else { return (point, nil) }
        var best: (id: SketchPointID, position: Point2, distance: Double)?
        for (id, position) in solvedSketch.points {
            let d = point.distance(to: position)
            if d <= snapRadius, best == nil || d < best!.distance { best = (id, position, d) }
        }
        guard let best else { return (point, nil) }
        return (best.position, best.id)
    }

    /// SS5.1 entities from a single start->end drag. Line/circle also run
    /// SS5.4 inference against the sketch's existing geometry and
    /// auto-accept every match (SS5.4 describes ghosted glyphs the user can
    /// reject via shake/tap; this v1 slice commits on lift only -- see
    /// ROADMAP.md's Phase 4 follow-ups). Rectangle already gets its own
    /// horizontal/vertical constraints from `SketchConstructionHelpers`, so
    /// it doesn't run inference separately.
    /// Returns whether an entity was actually added -- lets `sketchTouchEnded`
    /// (ROADMAP.md Phase 5c: one-shot tools) only auto-deselect back to
    /// Select on a real commit, not a degenerate drag (near-zero length/
    /// radius) that silently no-ops below.
    @discardableResult
    private func commitEntity(into sketch: inout Sketch, start: Point2, end: Point2) -> Bool {
        switch toolMode {
        case .none:
            return false

        case .line:
            guard start.distance(to: end) > 1e-6 else { return false }
            let p1 = sketch.addPoint(start)
            let p2 = sketch.addPoint(end)
            let entity = SketchEntity.line(p1: p1, p2: p2)
            let entityID = sketch.addEntity(entity)
            // An end the user snapped onto an existing point is exactly where
            // they meant it -- a horizontal/parallel guess on top could push
            // that point off its spot to satisfy a 3-degree tolerance.
            let snappedEnd = strokeStartSnap != nil || strokeEndSnap != nil
            for hint in SketchInference.inferConstraints(for: entity, newEntityID: entityID, in: sketch) {
                if snappedEnd {
                    switch hint.constraint {
                    case .horizontal, .vertical, .parallel: continue
                    default: break
                    }
                }
                sketch.addConstraint(hint.constraint)
            }
            return true

        case .rectangle:
            let width = abs(end.x - start.x)
            let height = abs(end.y - start.y)
            guard width > 1e-6, height > 1e-6 else { return false }
            let corner = Point2(x: min(start.x, end.x), y: min(start.y, end.y))
            let existing = sketch.points
            SketchConstructionHelpers.rectangle(in: &sketch, corner: corner, width: width, height: height)
            // A corner that landed exactly on an existing point (snapped) is
            // joined to it, not just left sitting on top of it.
            for (newID, position) in sketch.points where existing[newID] == nil {
                if let (otherID, _) = existing.first(where: { $0.value.distance(to: position) < 1e-6 }) {
                    sketch.addConstraint(.coincident(.point(newID), .point(otherID)))
                }
            }
            return true

        case .circle:
            let radius = start.distance(to: end)
            guard radius > 1e-6 else { return false }
            let center = sketch.addPoint(start)
            let entity = SketchEntity.circle(center: center, radius: radius)
            let entityID = sketch.addEntity(entity)
            for hint in SketchInference.inferConstraints(for: entity, newEntityID: entityID, in: sketch) {
                sketch.addConstraint(hint.constraint)
            }
            return true
        }
    }

    private func resolveActiveSketch() {
        guard let sketch = activeSketch else { return }
        do {
            solvedSketch = try SketchSolver.solve(sketch)
            sketchErrorMessage = nil
        } catch {
            // SS8.1: keep the last-good solved sketch on screen rather than
            // blanking it when a new stroke makes the system unsolvable.
            sketchErrorMessage = "\(error)"
        }
        updateSketchRenderGeometry()
    }


    // MARK: - Point-to-point sketch dimensions (ROADMAP.md Phase 6j)

    /// While on, tapping two sketch points dimensions the distance between them.
    @Published private(set) var pointDimensionMode = false
    @Published private(set) var dimensionFirstPoint: SketchPointID?
    @Published private(set) var selectedPointDimension: SketchConstraintID?
    private var lastDimensionPick = Date.distantPast

    struct PointDimension: Identifiable {
        let id: SketchConstraintID
        let a: SketchPointID
        let b: SketchPointID
        let value: Double
    }

    /// Distance constraints between two points that are *not* the two ends of a
    /// line -- a line's own length is that line's dimension, shown on the line.
    static func pointDimensions(in sketch: Sketch) -> [PointDimension] {
        var lineEnds: Set<[SketchPointID]> = []
        for case .line(let p1, let p2) in sketch.entities.values {
            lineEnds.insert([p1, p2]); lineEnds.insert([p2, p1])
        }
        return sketch.constraints.compactMap { id, constraint in
            guard case .distance(.point(let a), .point(let b), let value) = constraint,
                  !lineEnds.contains([a, b]) else { return nil }
            return PointDimension(id: id, a: a, b: b, value: value)
        }
        .sorted { $0.id.uuid.uuidString < $1.id.uuid.uuidString }
    }

    func togglePointDimensionMode() {
        guard activeSketch != nil else { return }
        pointDimensionMode.toggle()
        dimensionFirstPoint = nil
        if pointDimensionMode {
            toolMode = .none
            clearRegionSelection()
            selectedSketchEntity = nil
        }
        updateDimensionFirstHighlight()
    }

    private func updateDimensionFirstHighlight() {
        guard let first = dimensionFirstPoint, let p = solvedSketch?.points[first], let datum = sketchDatum else {
            if snapCandidatePointID == nil { sketchSnapHighlight = nil }
            return
        }
        sketchSnapHighlight = Self.circlePolyline(center: p, radius: 3).map { local in
            let world = datum.worldPoint(from: local)
            return SIMD3<Float>(Float(world.x), Float(world.y), Float(world.z))
        }
    }

    private func pickDimensionPoint(_ id: SketchPointID) {
        // A tap can arrive through both the raw-touch and the tap-recognizer
        // path; count it once.
        let now = Date()
        guard now.timeIntervalSince(lastDimensionPick) > 0.35 else { return }
        lastDimensionPick = now

        guard let first = dimensionFirstPoint else {
            dimensionFirstPoint = id
            updateDimensionFirstHighlight()
            return
        }
        dimensionFirstPoint = nil
        defer { updateDimensionFirstHighlight() }
        guard first != id, var sketch = activeSketch, let solved = solvedSketch,
              let a = solved.points[first], let b = solved.points[id] else { return }

        // Both ends of one line: that's the line's own dimension.
        if let line = sketch.entities.first(where: {
            if case .line(let p1, let p2) = $0.value { return (p1 == first && p2 == id) || (p1 == id && p2 == first) }
            return false
        }) {
            pointDimensionMode = false
            selectSketchEntity(line.key)
            return
        }
        if let existing = Self.pointDimensions(in: sketch).first(where: { ($0.a == first && $0.b == id) || ($0.a == id && $0.b == first) }) {
            selectedPointDimension = existing.id
            dimensionValue = existing.value
            return
        }
        let cid = sketch.addConstraint(.distance(.point(first), .point(id), a.distance(to: b)))
        activeSketch = sketch
        selectedPointDimension = cid
        dimensionValue = a.distance(to: b)
        resolveActiveSketch()
    }

    func commitPointDimension() {
        guard let cid = selectedPointDimension, var sketch = activeSketch,
              case .distance(let a, let b, _)? = sketch.constraints[cid], dimensionValue > 0 else { return }
        sketch.constraints[cid] = .distance(a, b, dimensionValue)
        activeSketch = sketch
        resolveActiveSketch()
    }

    func deleteSelectedPointDimension() {
        guard let cid = selectedPointDimension, var sketch = activeSketch else { return }
        sketch.constraints[cid] = nil
        activeSketch = sketch
        selectedPointDimension = nil
        resolveActiveSketch()
    }

    /// Adds each point-to-point dimension's label and line to the sketch's
    /// dimension overlays (same amber as a line's own dimension).
    private func appendPointDimensions(sketch: Sketch, solved: SolvedSketch, datum: Datum) {
        func world(_ p: Point2) -> SIMD3<Float> {
            let w = datum.worldPoint(from: p)
            return SIMD3<Float>(Float(w.x), Float(w.y), Float(w.z))
        }
        var lines: [[SIMD3<Float>]] = []
        for dim in Self.pointDimensions(in: sketch) {
            guard let a = solved.points[dim.a], let b = solved.points[dim.b] else { continue }
            let mid = Point2(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            sketchDimensionLabels.append(SketchDimensionLabel(
                id: SketchEntityID(uuid: dim.id.uuid), text: String(format: "%.1f", a.distance(to: b)),
                worldPosition: world(mid)))
            lines.append([world(a), world(b)])
            let len = a.distance(to: b)
            guard len > 1e-6 else { continue }
            let u = (x: (b.x - a.x) / len, y: (b.y - a.y) / len)
            for segment in Self.arrowheadSegments(at: a, pointingAlong: (-u.x, -u.y))
                + Self.arrowheadSegments(at: b, pointingAlong: u) {
                lines.append(segment.map(world))
            }
        }
        sketchDimensionLines += lines
    }

    // MARK: - Phase 5: sketch entity selection + dimensioning

    /// Finds the nearest committed entity (line/circle/arc) to `point`
    /// within `entitySelectionRadius`, selects it, and seeds `dimensionValue`
    /// with its current solved length/radius -- the "sketch it roughly,
    /// then type an exact number" fix.
    private func selectNearestEntity(near point: Point2) {
        guard let sketch = activeSketch else { return }
        var best: (id: SketchEntityID, distance: Double)?
        for (id, entity) in sketch.entities {
            guard let distance = distance(from: point, to: entity, id: id, in: sketch) else { continue }
            if distance <= selectionRadius, best == nil || distance < best!.distance {
                best = (id, distance)
            }
        }

        selectedSketchEntity = best?.id
        guard let id = best?.id else { return }
        seedDimensionValue(for: id)
    }

    /// Shortest distance from `point` to an entity's drawn geometry, from the
    /// solved positions the user is looking at.
    private func distance(from point: Point2, to entity: SketchEntity, id: SketchEntityID, in sketch: Sketch) -> Double? {
        func position(_ id: SketchPointID) -> Point2? { solvedSketch?.points[id] ?? sketch.points[id] }
        switch entity {
        case .line(let p1, let p2):
            guard let a = position(p1), let b = position(p2) else { return nil }
            return Self.distance(from: point, toSegment: a, b)
        case .circle(let center, let radius), .arc(let center, let radius, _, _):
            guard let c = position(center) else { return nil }
            return abs(point.distance(to: c) - (solvedSketch?.radii[id] ?? radius))
        }
    }

    /// Selects a sketch entity by ID directly -- the label-overlay tap path
    /// (ROADMAP.md Phase 5b: every entity's current dimension is now shown
    /// as an always-visible, directly-tappable on-screen label) shares this
    /// with `selectNearestEntity`'s geometric-tap fallback rather than
    /// duplicating the dimension-seeding logic.
    func selectSketchEntity(_ id: SketchEntityID) {
        if let sketch = activeSketch,
           let free = Self.pointDimensions(in: sketch).first(where: { $0.id.uuid == id.uuid }) {
            clearRegionSelection()
            selectedSketchEntity = nil
            selectedPointDimension = free.id
            dimensionValue = free.value
            return
        }
        guard activeSketch?.entities[id] != nil else { return }
        selectedPointDimension = nil
        clearRegionSelection() // one selection at a time, same as a tap
        selectedSketchEntity = id
        seedDimensionValue(for: id)
    }

    private func seedDimensionValue(for id: SketchEntityID) {
        guard let sketch = activeSketch, let entity = sketch.entities[id] else { return }
        func position(_ id: SketchPointID) -> Point2? { solvedSketch?.points[id] ?? sketch.points[id] }
        switch entity {
        case .line(let p1, let p2):
            if let a = position(p1), let b = position(p2) { dimensionValue = a.distance(to: b) }
        case .circle(_, let radius):
            dimensionValue = solvedSketch?.radii[id] ?? radius
        case .arc(_, let radius, _, _):
            dimensionValue = solvedSketch?.radii[id] ?? radius
        }
    }

    private static func distance(from p: Point2, toSegment a: Point2, _ b: Point2) -> Double {
        let abx = b.x - a.x
        let aby = b.y - a.y
        let lengthSquared = abx * abx + aby * aby
        guard lengthSquared > 1e-12 else { return p.distance(to: a) }
        let t = max(0, min(1, ((p.x - a.x) * abx + (p.y - a.y) * aby) / lengthSquared))
        return p.distance(to: Point2(x: a.x + abx * t, y: a.y + aby * t))
    }

    /// Adds or updates (never accumulates, see `dimensionConstraints`) the
    /// selected entity's driving constraint -- `.distance` for a line
    /// (covers a rectangle's edges too, since a rectangle is just four
    /// lines per SS5.1), `.radius` for a circle/arc -- and re-solves.
    func commitDimension() {
        guard let selectedSketchEntity, var sketch = activeSketch,
              let entity = sketch.entities[selectedSketchEntity] else { return }

        switch entity {
        case .line(let p1, let p2):
            setOrUpdateConstraint(ownerKey: selectedSketchEntity, in: &sketch) {
                .distance(.point(p1), .point(p2), self.dimensionValue)
            }
        case .circle, .arc:
            setOrUpdateConstraint(ownerKey: selectedSketchEntity, in: &sketch) {
                .radius(selectedSketchEntity, self.dimensionValue)
            }
        }

        activeSketch = sketch
        resolveActiveSketch()
    }

    private func setOrUpdateConstraint(ownerKey: SketchEntityID, in sketch: inout Sketch, make: () -> SketchConstraint) {
        if let existingID = dimensionConstraints[ownerKey] {
            sketch.constraints[existingID] = make()
        } else {
            let newID = sketch.addConstraint(make())
            dimensionConstraints[ownerKey] = newID
        }
    }

    /// A cheap, solve-free preview of the shape being dragged out, shown
    /// alongside the already-committed (solved) sketch geometry -- SS5.4's
    /// "ghosted... during the stroke," simplified to the shape itself
    /// rather than separate inference glyphs.
    private func updateLivePreview(current rawCurrent: Point2) {
        guard let strokeStart else { return }
        // The end of the stroke snaps too, and the ring shows what it will
        // land on -- before lifting, not after.
        let end = snapped(rawCurrent)
        strokeEndSnap = end.pointID
        snapCandidatePointID = end.pointID ?? strokeStartSnap
        let current = end.position
        let preview: [Point2]
        switch toolMode {
        case .none:
            preview = []
        case .line:
            preview = [strokeStart, current]
        case .rectangle:
            let minX = min(strokeStart.x, current.x), maxX = max(strokeStart.x, current.x)
            let minY = min(strokeStart.y, current.y), maxY = max(strokeStart.y, current.y)
            preview = [
                Point2(x: minX, y: minY), Point2(x: maxX, y: minY),
                Point2(x: maxX, y: maxY), Point2(x: minX, y: maxY),
                Point2(x: minX, y: minY),
            ]
        case .circle:
            preview = Self.circlePolyline(center: strokeStart, radius: strokeStart.distance(to: current))
        }
        updateSketchRenderGeometry(previewPolyline: preview)
    }

    private func updateSketchRenderGeometry(previewPolyline: [Point2]? = nil) {
        guard let sketch = activeSketch, let datum = sketchDatum else {
            sketchPolylines = []
            sketchDimensionLabels = []
            sketchDimensionLines = []
            clearRegionSelection()
            regionCount = 0
            return
        }
        var localPolylines: [[Point2]] = []
        if let solvedSketch {
            localPolylines += Self.committedPolylines(sketch: sketch, solved: solvedSketch)
        }
        if let previewPolyline {
            localPolylines.append(previewPolyline)
        }
        sketchPolylines = localPolylines.map { polyline in
            polyline.map { local in
                let world = datum.worldPoint(from: local)
                return SIMD3<Float>(Float(world.x), Float(world.y), Float(world.z))
            }
        }

        refreshSelectedEntityOutline()
        if let solvedSketch {
            let suppressed = Self.suppressedParallelDuplicateLines(sketch: sketch, solved: solvedSketch)
            sketchDimensionLabels = Self.dimensionLabels(sketch: sketch, solved: solvedSketch, datum: datum, suppressing: suppressed, placements: dimensionPlacements)
            sketchDimensionLines = Self.dimensionLines(sketch: sketch, solved: solvedSketch, datum: datum, suppressing: suppressed, placements: dimensionPlacements)
            appendPointDimensions(sketch: sketch, solved: solvedSketch, datum: datum)
            refreshRegions(sketch: sketch, solved: solvedSketch, datum: datum)
        } else {
            sketchDimensionLabels = []
            sketchDimensionLines = []
            clearRegionSelection()
            regionCount = 0
        }
    }

    /// Recomputes how many closed regions the sketch has, and re-resolves
    /// the current selection against them (ROADMAP.md Phase 6a). Re-resolving
    /// every time is what keeps the highlight glued to the geometry while
    /// the user drags a corner or retypes a dimension -- and drops the
    /// selection the moment its seed point stops being inside anything,
    /// which correctly re-ghosts the Extrude tool rather than leaving it
    /// armed over a region that no longer exists.
    private func refreshRegions(sketch: Sketch, solved: SolvedSketch, datum: Datum) {
        let regions = (try? SketchProfileBuilder.buildRegions(sketch: sketch, solved: solved)) ?? []
        regionCount = regions.count

        guard let selectedRegion,
              let match = regions.first(where: {
                  SketchProfileBuilder.contains(point: selectedRegion.seedPoint, region: $0)
              })
        else {
            clearRegionSelection()
            return
        }
        selectedRegionOutline = Self.worldOutline(of: match, datum: datum)
        selectedRegionSegments = match
        selectedRegionEntityIDs = entities(bounding: match, in: sketch, solved: solved)
    }

    /// The entities whose geometry makes up `region`'s boundary. A region is
    /// a list of `ProfileSegment`s with no entity IDs, so this matches by
    /// position: an entity belongs if three of its own points (ends and
    /// middle) all lie on the region's flattened outline. That tolerance has
    /// to cover the flattening's own chord error on a circle or arc.
    private func entities(bounding region: [ProfileSegment], in sketch: Sketch, solved: SolvedSketch) -> Set<SketchEntityID> {
        var outline = SketchProfileBuilder.flattened(region)
        guard outline.count >= 2 else { return [] }
        if let first = outline.first, let last = outline.last, first != last { outline.append(first) }
        func onOutline(_ p: Point2, tolerance: Double) -> Bool {
            for i in 0..<(outline.count - 1) where Self.distance(from: p, toSegment: outline[i], outline[i + 1]) <= tolerance {
                return true
            }
            return false
        }
        var result: Set<SketchEntityID> = []
        for (id, entity) in sketch.entities {
            switch entity {
            case .line(let p1, let p2):
                guard let a = solved.points[p1], let b = solved.points[p2] else { continue }
                let mid = Point2(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
                if [a, mid, b].allSatisfy({ onOutline($0, tolerance: 1e-3) }) { result.insert(id) }
            case .circle(let center, _):
                guard let c = solved.points[center], let r = solved.radii[id] else { continue }
                let tol = 1e-3 + 0.01 * r
                let samples = [0.0, Double.pi / 2, Double.pi].map {
                    Point2(x: c.x + r * cos($0), y: c.y + r * sin($0))
                }
                if samples.allSatisfy({ onOutline($0, tolerance: tol) }) { result.insert(id) }
            case .arc(let center, _, _, _):
                guard let c = solved.points[center], let r = solved.radii[id], let angles = solved.arcAngles[id] else { continue }
                var end = angles.end
                if end < angles.start { end += 2 * Double.pi }
                let tol = 1e-3 + 0.01 * r
                let samples = [angles.start, (angles.start + end) / 2, end].map {
                    Point2(x: c.x + r * cos($0), y: c.y + r * sin($0))
                }
                if samples.allSatisfy({ onOutline($0, tolerance: tol) }) { result.insert(id) }
            }
        }
        return result
    }

    /// Draws the selected entity (if any) as a highlight.
    private func refreshSelectedEntityOutline() {
        guard let id = selectedSketchEntity, let sketch = activeSketch, let datum = sketchDatum,
              let solved = solvedSketch, let entity = sketch.entities[id] else {
            selectedEntityOutline = nil
            return
        }
        let local: [Point2]
        switch entity {
        case .line(let p1, let p2):
            guard let a = solved.points[p1], let b = solved.points[p2] else { selectedEntityOutline = nil; return }
            local = [a, b]
        case .circle(let center, _):
            guard let c = solved.points[center], let r = solved.radii[id] else { selectedEntityOutline = nil; return }
            local = Self.circlePolyline(center: c, radius: r)
        case .arc(let center, _, _, _):
            guard let c = solved.points[center], let r = solved.radii[id], let angles = solved.arcAngles[id] else {
                selectedEntityOutline = nil; return
            }
            local = Self.arcPolyline(center: c, radius: r, start: angles.start, end: angles.end)
        }
        selectedEntityOutline = local.map { point in
            let world = datum.worldPoint(from: point)
            return SIMD3<Float>(Float(world.x), Float(world.y), Float(world.z))
        }
    }

    // MARK: - Delete / move the selection

    /// The entities Delete and Move act on: the one selected entity, else
    /// every edge of the selected shape.
    private var selectionEntityIDs: Set<SketchEntityID> {
        if let id = selectedSketchEntity { return [id] }
        return selectedRegionEntityIDs
    }

    /// Removes the selected line/circle/shape from the sketch. A shape takes
    /// all of its edges with it; points and constraints that only existed
    /// for them go too (`Sketch.removeEntities`).
    func deleteSketchSelection() {
        guard var sketch = activeSketch else { return }
        let ids = selectionEntityIDs
        guard !ids.isEmpty else { return }
        sketch.removeEntities(ids)
        dimensionConstraints = dimensionConstraints.filter { sketch.entities[$0.key] != nil }
        for id in ids { dimensionPlacements.removeValue(forKey: id) }
        selectedSketchEntity = nil
        clearRegionSelection()
        activeSketch = sketch
        if sketch.entities.isEmpty {
            solvedSketch = nil
            sketchErrorMessage = nil
            updateSketchRenderGeometry()
        } else {
            resolveActiveSketch()
        }
    }

    /// Whether `point` is on the selection's body -- on the selected line or
    /// circle, or inside / on the edge of the selected shape. Decides if a
    /// Select-mode touch-down starts moving the selection instead of orbiting.
    func isPointOnSketchSelection(_ point: Point2, radius: Double) -> Bool {
        guard let sketch = activeSketch else { return false }
        if let id = selectedSketchEntity, let entity = sketch.entities[id] {
            return (distance(from: point, to: entity, id: id, in: sketch) ?? .infinity) <= radius
        }
        if let segments = selectedRegionSegments {
            if SketchProfileBuilder.contains(point: point, region: segments) { return true }
            for id in selectedRegionEntityIDs {
                if let entity = sketch.entities[id],
                   (distance(from: point, to: entity, id: id, in: sketch) ?? .infinity) <= radius { return true }
            }
        }
        return false
    }

    private func beginSelectionMove(at point: Point2) {
        guard let sketch = activeSketch, let solved = solvedSketch else { return }
        var originals: [SketchPointID: Point2] = [:]
        for id in selectionEntityIDs {
            for pointID in sketch.entities[id]?.pointIDs ?? [] {
                if let position = solved.points[pointID] { originals[pointID] = position }
            }
        }
        guard !originals.isEmpty else { return }
        selectionMove = SelectionMove(
            start: point, originals: originals,
            regionOutline: selectedRegionOutline, entityOutline: selectedEntityOutline)
    }

    /// Shows the selection at its dragged position without touching the
    /// solver -- same cheap-preview / real-solve-on-release split as
    /// dragging a point.
    private func previewSelectionMove(to point: Point2) {
        guard var move = selectionMove, let datum = sketchDatum else { return }
        move.delta = Point2(x: point.x - move.start.x, y: point.y - move.start.y)
        selectionMove = move
        var overrides: [SketchPointID: Point2] = [:]
        for (id, original) in move.originals {
            overrides[id] = Point2(x: original.x + move.delta.x, y: original.y + move.delta.y)
        }
        updatePreviewGeometry(overrides: overrides)

        // The highlight rides along.
        let origin = datum.worldPoint(from: .zero)
        let moved = datum.worldPoint(from: move.delta)
        let shift = SIMD3<Float>(Float(moved.x - origin.x), Float(moved.y - origin.y), Float(moved.z - origin.z))
        selectedRegionOutline = move.regionOutline.map { $0.map { $0 + shift } }
        selectedEntityOutline = move.entityOutline.map { $0.map { $0 + shift } }
    }

    private func commitSelectionMove() {
        defer { selectionMove = nil }
        guard let move = selectionMove, var sketch = activeSketch else { return }
        guard move.delta.distance(to: .zero) > Self.tapVsDragThreshold else {
            updateSketchRenderGeometry() // a tap on the selection, not a move
            return
        }
        let moved = Set(move.originals.keys)
        for (id, original) in move.originals {
            sketch.points[id] = Point2(x: original.x + move.delta.x, y: original.y + move.delta.y)
        }
        // Snaps to geometry that did NOT move would pull the selection
        // straight back -- moving it is how the user detaches it, same as
        // pulling a snapped point apart (Phase 5e).
        let detached = sketch.constraints.filter { _, constraint in
            guard case .coincident(let a, let b) = constraint,
                  case .point(let pa) = a, case .point(let pb) = b else { return false }
            return moved.contains(pa) != moved.contains(pb)
        }.map(\.key)
        for id in detached { sketch.constraints.removeValue(forKey: id) }

        if let region = selectedRegion {
            selectedRegion = SketchRegionRef(seedPoint: Point2(
                x: region.seedPoint.x + move.delta.x, y: region.seedPoint.y + move.delta.y))
        }
        activeSketch = sketch
        resolveActiveSketch()
    }

    /// A plain tap on the sketch plane while in Select mode (ROADMAP.md
    /// Phase 6a) -- routed from `MetalView.Coordinator.handleTap`, which is
    /// the only tap path that survives Select mode (the raw-touch stream
    /// only claims a touch there when it lands on something grabbable).
    /// Tapping inside a closed region selects it; tapping anywhere else
    /// clears the selection.
    func sketchTapped(_ point: Point2) {
        guard activeSketch != nil, toolMode == .none else { return }
        if pointDimensionMode {
            if let solvedSketch {
                let hit = solvedSketch.points
                    .map { (id: $0.key, d: point.distance(to: $0.value)) }
                    .filter { $0.d <= snapRadius * 1.5 }
                    .min { $0.d < $1.d }
                if let hit { pickDimensionPoint(hit.id) }
            }
            return
        }
        // A line or circle under the finger wins (so it can be deleted or
        // moved on its own); otherwise the closed shape it's inside.
        selectNearestEntity(near: point)
        if selectedSketchEntity != nil {
            clearRegionSelection()
        } else {
            selectRegion(containing: point)
        }
        refreshSelectedEntityOutline()
    }

    /// Selects the region containing `point` (a sketch-plane tap), or clears
    /// the selection if the tap landed outside every region -- tapping empty
    /// space to deselect is the same gesture users expect everywhere else.
    /// The stored reference is the *tap point itself* rather than, say, the
    /// region's centroid: it's already known to be inside, it survives the
    /// region being reshaped around it, and it needs no recomputation.
    private func selectRegion(containing point: Point2) {
        guard let sketch = activeSketch, let solved = solvedSketch, let datum = sketchDatum,
              let regions = try? SketchProfileBuilder.buildRegions(sketch: sketch, solved: solved),
              let match = regions.first(where: { SketchProfileBuilder.contains(point: point, region: $0) })
        else {
            clearRegionSelection()
            return
        }
        selectedSketchEntity = nil // a region and an entity are different selections
        selectedRegion = SketchRegionRef(seedPoint: point)
        selectedRegionOutline = Self.worldOutline(of: match, datum: datum)
        selectedRegionSegments = match
        selectedRegionEntityIDs = entities(bounding: match, in: sketch, solved: solved)
    }

    private func clearRegionSelection() {
        selectedRegion = nil
        selectedRegionOutline = nil
        selectedRegionEntityIDs = []
        selectedRegionSegments = nil
    }

    /// A region's boundary as a closed world-space polyline for the
    /// selection highlight -- the same flattening the kernel's own
    /// point-in-region test uses, so what's highlighted is exactly what a
    /// tap would hit.
    private static func worldOutline(of region: [ProfileSegment], datum: Datum) -> [SIMD3<Float>]? {
        var local = SketchProfileBuilder.flattened(region)
        guard local.count >= 3 else { return nil }
        if let first = local.first, let last = local.last, first.distance(to: last) > 1e-9 {
            local.append(first)
        }
        return local.map { point in
            let world = datum.worldPoint(from: point)
            return SIMD3<Float>(Float(world.x), Float(world.y), Float(world.z))
        }
    }

    /// Which line entities to hide from dimension display because a
    /// parallel, equal-length twin already shows it (ROADMAP.md Phase 5d).
    /// A rectangle's opposite sides come out equal purely from
    /// `SketchConstructionHelpers.rectangle`'s shared corners + horizontal/
    /// vertical constraints -- there's no separate "equal length"
    /// constraint doing it -- so showing a dimension on both is always
    /// redundant; editing either still moves both, unaffected by this
    /// (display-only). Groups lines by (rounded length, canonical
    /// direction -- sign-normalized so a line and its reverse-wound twin
    /// still match); within a group of 2+, keeps only one (stable but
    /// arbitrary tie-break) visible.
    private static func suppressedParallelDuplicateLines(sketch: Sketch, solved: SolvedSketch) -> Set<SketchEntityID> {
        struct Key: Hashable {
            let length: Int // rounded to 0.01mm
            let dx: Int // rounded direction components (x1000), sign-canonicalized
            let dy: Int
        }
        var groups: [Key: [SketchEntityID]] = [:]
        for (id, entity) in sketch.entities {
            guard case .line(let p1, let p2) = entity,
                  let a = solved.points[p1], let b = solved.points[p2] else { continue }
            let dx = b.x - a.x, dy = b.y - a.y
            let length = (dx * dx + dy * dy).squareRoot()
            guard length > 1e-6 else { continue }
            var ux = dx / length, uy = dy / length
            if ux < -1e-9 || (abs(ux) < 1e-9 && uy < 0) {
                ux = -ux; uy = -uy
            }
            let key = Key(length: Int((length * 100).rounded()), dx: Int((ux * 1000).rounded()), dy: Int((uy * 1000).rounded()))
            groups[key, default: []].append(id)
        }
        var suppressed: Set<SketchEntityID> = []
        for (_, ids) in groups where ids.count > 1 {
            let sorted = ids.sorted { $0.uuid.uuidString < $1.uuid.uuidString }
            suppressed.formUnion(sorted.dropFirst())
        }
        return suppressed
    }

    /// Always-visible length/radius labels for every committed entity --
    /// ROADMAP.md Phase 5b's fix for "how do I select a line to edit its
    /// dimension": rather than requiring a precise, unmarked geometric tap
    /// (`selectNearestEntity`), every entity's current value is shown
    /// on-screen (via `Renderer.project`, in `ContentView`) and directly
    /// tappable (`selectSketchEntity`). A line's label sits *on its own
    /// dimension line* -- at `alongFraction` between the two arrowheads
    /// (0.5, the midpoint, until dragged: Phase 5i) on the line offset
    /// perpendicular by `perpendicular` (0, inline with the entity itself,
    /// until dragged: Phase 5g) -- see `dimensionLines`' doc comment for why
    /// an offset is safe now when a Phase 5c/5d *auto-computed* one wasn't.
    /// `suppressing` (see `suppressedParallelDuplicateLines`) skips a
    /// redundant twin -- a rectangle's opposite sides are always equal by
    /// construction, so there's no need to show both.
    private static func dimensionLabels(
        sketch: Sketch, solved: SolvedSketch, datum: Datum,
        suppressing: Set<SketchEntityID>, placements: [SketchEntityID: DimensionPlacement]
    ) -> [SketchDimensionLabel] {
        var labels: [SketchDimensionLabel] = []
        for (id, entity) in sketch.entities {
            guard !suppressing.contains(id) else { continue }
            let localPosition: Point2
            let text: String
            switch entity {
            case .line(let p1, let p2):
                guard let a = solved.points[p1], let b = solved.points[p2] else { continue }
                let placement = placements[id] ?? .inline
                let (lineA, lineB) = lineOffsetEndpoints(a: a, b: b, offset: placement.perpendicular) ?? (a, b)
                localPosition = Point2(
                    x: lineA.x + (lineB.x - lineA.x) * placement.alongFraction,
                    y: lineA.y + (lineB.y - lineA.y) * placement.alongFraction)
                text = String(format: "%.1f", a.distance(to: b))
            case .circle(let center, _):
                guard let c = solved.points[center], let r = solved.radii[id] else { continue }
                localPosition = Point2(x: c.x + r, y: c.y)
                text = String(format: "R%.1f", r)
            case .arc(let center, _, _, _):
                guard let c = solved.points[center], let r = solved.radii[id] else { continue }
                localPosition = Point2(x: c.x + r, y: c.y)
                text = String(format: "R%.1f", r)
            }
            let world = datum.worldPoint(from: localPosition)
            labels.append(SketchDimensionLabel(
                id: id, text: text,
                worldPosition: SIMD3<Float>(Float(world.x), Float(world.y), Float(world.z))))
        }
        return labels
    }

    /// Two short segments forming an arrowhead chevron with its point at
    /// `tip`, pointing along `direction` (a unit vector) -- e.g. `<` is
    /// `arrowheadSegments(at: someTip, pointingAlong: (-1, 0))`.
    private static func arrowheadSegments(at tip: Point2, pointingAlong direction: (x: Double, y: Double)) -> [[Point2]] {
        func rotate(_ v: (x: Double, y: Double), by angle: Double) -> (x: Double, y: Double) {
            let c = cos(angle), s = sin(angle)
            return (v.x * c - v.y * s, v.x * s + v.y * c)
        }
        let back = (x: -direction.x, y: -direction.y)
        let c1 = rotate(back, by: arrowHalfAngleRadians)
        let c2 = rotate(back, by: -arrowHalfAngleRadians)
        let p1 = Point2(x: tip.x + c1.x * arrowLength, y: tip.y + c1.y * arrowLength)
        let p2 = Point2(x: tip.x + c2.x * arrowLength, y: tip.y + c2.y * arrowLength)
        return [[tip, p1], [tip, p2]]
    }

    /// `a`/`b` offset perpendicular to the line by `offset` (signed, mm) --
    /// shared by `dimensionLabels`/`dimensionLines` (drawing) and
    /// `AppModel.activeDimensionLinePositions` (hit-testing), so both agree
    /// on exactly where a dimension currently renders. `nil` for a
    /// degenerate (near-zero-length) line.
    private static func lineOffsetEndpoints(a: Point2, b: Point2, offset: Double) -> (Point2, Point2)? {
        let dx = b.x - a.x, dy = b.y - a.y
        let len = (dx * dx + dy * dy).squareRoot()
        guard len > 1e-6 else { return nil }
        let ux = dx / len, uy = dy / len
        let nx = -uy, ny = ux
        return (
            Point2(x: a.x + nx * offset, y: a.y + ny * offset),
            Point2(x: b.x + nx * offset, y: b.y + ny * offset)
        )
    }

    /// Real CAD-style dimension annotations (ROADMAP.md Phase 5d, offset
    /// dragging added Phase 5g, terminator bars Phase 5i) -- a perpendicular
    /// `|` bar closing each end and an outward-facing arrowhead inside it,
    /// i.e. `|<------12.0------>|`. **Inline with the line by default, not an
    /// automatic perpendicular offset**: Phase 5c originally offset the
    /// dimension line to the side (standard drafting style) *automatically*,
    /// but on any closed loop built from consistently-wound connected lines
    /// (e.g. every rectangle from `SketchConstructionHelpers.rectangle`), a
    /// single fixed perpendicular direction offset *every* side toward the
    /// same side consistently -- which, for a closed loop, means toward the
    /// interior on some sides and away on others, visibly crossing the
    /// shape. Phase 5d's fix was to stop auto-offsetting at all; Phase 5g
    /// reintroduces an offset, but only ever a user-chosen one (`placements`,
    /// dragged via `updateDimensionPlacement`), which has no "which direction
    /// is wrong" failure mode since the user picked it. For a circle/arc, a
    /// radial line from center to the labeled edge point plus one outward
    /// arrowhead -- always inline, unaffected by `placements` (Phase 5g's
    /// explicit scope trim: only line dimensions are draggable). `suppressing`:
    /// see `dimensionLabels`' doc comment -- kept in sync so a hidden label
    /// never leaves an orphaned dimension line behind.
    private static func dimensionLines(
        sketch: Sketch, solved: SolvedSketch, datum: Datum,
        suppressing: Set<SketchEntityID>, placements: [SketchEntityID: DimensionPlacement]
    ) -> [[SIMD3<Float>]] {
        var localPolylines: [[Point2]] = []

        for (id, entity) in sketch.entities {
            guard !suppressing.contains(id) else { continue }
            switch entity {
            case .line(let p1, let p2):
                guard let a = solved.points[p1], let b = solved.points[p2] else { continue }
                let dx = b.x - a.x, dy = b.y - a.y
                let len = (dx * dx + dy * dy).squareRoot()
                guard len > 1e-6 else { continue }
                let ux = dx / len, uy = dy / len
                let nx = -uy, ny = ux

                /// The `|` terminator bar closing one end of the dimension
                /// line: perpendicular to the line, centred on `end`.
                func tick(at end: Point2) -> [Point2] {
                    [
                        Point2(x: end.x - nx * dimensionTickHalfLength, y: end.y - ny * dimensionTickHalfLength),
                        Point2(x: end.x + nx * dimensionTickHalfLength, y: end.y + ny * dimensionTickHalfLength),
                    ]
                }

                let placement = placements[id] ?? .inline
                if placement.perpendicular == 0 {
                    localPolylines.append([a, b])
                    localPolylines.append(tick(at: a))
                    localPolylines.append(tick(at: b))
                    localPolylines += arrowheadSegments(at: a, pointingAlong: (-ux, -uy))
                    localPolylines += arrowheadSegments(at: b, pointingAlong: (ux, uy))
                } else if let (offA, offB) = lineOffsetEndpoints(a: a, b: b, offset: placement.perpendicular) {
                    // Extension lines out from the geometry to the offset
                    // dimension line -- these already read as the `|` at each
                    // end, so no separate tick is drawn in this case.
                    localPolylines.append([a, offA])
                    localPolylines.append([b, offB])
                    localPolylines.append([offA, offB])
                    localPolylines += arrowheadSegments(at: offA, pointingAlong: (-ux, -uy))
                    localPolylines += arrowheadSegments(at: offB, pointingAlong: (ux, uy))
                }

            case .circle(let center, _):
                guard let c = solved.points[center], let r = solved.radii[id] else { continue }
                let edge = Point2(x: c.x + r, y: c.y)
                localPolylines.append([c, edge])
                localPolylines += arrowheadSegments(at: edge, pointingAlong: (1, 0))

            case .arc(let center, _, _, _):
                guard let c = solved.points[center], let r = solved.radii[id] else { continue }
                let edge = Point2(x: c.x + r, y: c.y)
                localPolylines.append([c, edge])
                localPolylines += arrowheadSegments(at: edge, pointingAlong: (1, 0))
            }
        }

        return localPolylines.map { polyline in
            polyline.map { local in
                let world = datum.worldPoint(from: local)
                return SIMD3<Float>(Float(world.x), Float(world.y), Float(world.z))
            }
        }
    }

    private static func committedPolylines(sketch: Sketch, solved: SolvedSketch) -> [[Point2]] {
        var result: [[Point2]] = []
        for (id, entity) in sketch.entities {
            switch entity {
            case .line(let p1, let p2):
                guard let a = solved.points[p1], let b = solved.points[p2] else { continue }
                result.append([a, b])
            case .circle(let center, _):
                guard let c = solved.points[center], let r = solved.radii[id] else { continue }
                result.append(circlePolyline(center: c, radius: r))
            case .arc(let center, _, _, _):
                guard let c = solved.points[center], let r = solved.radii[id], let angles = solved.arcAngles[id] else { continue }
                result.append(arcPolyline(center: c, radius: r, start: angles.start, end: angles.end))
            }
        }
        return result
    }

    private static func circlePolyline(center: Point2, radius: Double, steps: Int = 32) -> [Point2] {
        (0...steps).map { i in
            let angle = Double(i) / Double(steps) * 2 * Double.pi
            return Point2(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
        }
    }

    private static func arcPolyline(center: Point2, radius: Double, start: Double, end: Double, steps: Int = 24) -> [Point2] {
        (0...steps).map { i in
            let t = start + (end - start) * Double(i) / Double(steps)
            return Point2(x: center.x + radius * cos(t), y: center.y + radius * sin(t))
        }
    }

    // MARK: - Picking (Phase 3, extended Phase 5)

    /// Face picks stay a label only (Phase 3's original scope) -- neither
    /// fillet/chamfer nor boolean need a face selection. Edge picks also
    /// feed `pickedEdgePoint` while armed (`edgeSelectionMode ==
    /// .tapToSelect`), by looking up that edge's already-computed polyline
    /// in `edges` (Phase 3's `k_edge_polylines`) rather than needing any new
    /// renderer/bridge plumbing.
    func handlePick(_ pick: PickResult?) {
        if moveToolActive {
            selectBodyToMove(pick)
            return
        }
        if measureToolActive {
            measurePick(pick)
            return
        }
        switch pick {
        case .face(let index):
            selectionLabel = "Face \(index)"
            selectFace(at: index)
        case .edge(let index):
            clearFaceSelection()
            selectionLabel = "Edge \(index)"
            // Only the tip's own edges are fillet/chamfer targets: a staged
            // body is drawn alongside it (ROADMAP.md Phase 6a) but isn't
            // what a fillet would be applied to, and its edge indices are
            // shifted above `pickableEdgeIndexLimit` precisely so a tap on
            // one can be told apart here rather than silently filleting the
            // wrong solid.
            if edgeSelectionMode == .tapToSelect, previewingStagedBodyID == nil,
               index < pickableEdgeIndexLimit,
               let polyline = edges?.polylines.first(where: { $0.edgeIndex == index }) {
                pickedEdgePoint = Self.midpoint(of: polyline)
            }
        case nil:
            selectionLabel = nil
            clearFaceSelection()
        }
    }

    // MARK: - Phase 6b: picking a face to sketch on

    /// Turns a picked face index into a sketch plane candidate, or explains
    /// why it can't be one. Everything a sketch needs is resolved *now*, at
    /// pick time, so the sidebar can say whether the button will work before
    /// the user presses it -- rather than starting a sketch and failing.
    private func selectFace(at index: Int) {
        guard activeSketch == nil else {
            // Mid-sketch, a viewport tap means "select a region" (Phase 6a),
            // and the face that seated this sketch is already recorded in it.
            clearFaceSelection()
            return
        }
        guard previewingStagedBodyID == nil else {
            selectedFace = nil
            faceSelectionProblem = "Stop previewing the staged body to sketch on the model."
            return
        }
        guard let tip = features.last, index < pickableFaceIndexLimit else {
            selectedFace = nil
            faceSelectionProblem = features.isEmpty
                ? nil
                : "That face belongs to a staged body -- combine it in first."
            return
        }
        guard let shape = evaluatedShapes[tip.nodeID] else {
            selectedFace = nil
            faceSelectionProblem = nil
            return
        }
        do {
            let plane = try shape.planarFace(at: index)
            selectedFace = FaceSelection(
                node: tip.nodeID, faceIndex: index, point: plane.origin, normal: plane.normal)
            faceSelectionProblem = nil
        } catch {
            selectedFace = nil
            faceSelectionProblem = "That face is curved -- a sketch needs a flat one."
        }
    }

    private func clearFaceSelection() {
        selectedFace = nil
        faceSelectionProblem = nil
    }

    /// Re-resolves the standing face selection against the shape that just
    /// finished evaluating -- an edit elsewhere in the timeline can move (or
    /// remove) the face that was picked before it, and a stale centroid would
    /// seat the next sketch somewhere the user never pointed at.
    private func refreshFaceSelection() {
        guard let selectedFace else { return }
        guard let tip = features.last, tip.nodeID == selectedFace.node,
              let shape = evaluatedShapes[selectedFace.node],
              let plane = try? shape.planarFace(nearestTo: selectedFace.point, facing: selectedFace.normal)
        else {
            clearFaceSelection()
            return
        }
        self.selectedFace = FaceSelection(
            node: selectedFace.node, faceIndex: plane.faceIndex, point: plane.origin, normal: plane.normal)
    }

    private static func midpoint(of polyline: EdgePolylines.Polyline) -> Point3 {
        let count = polyline.pointCount
        guard count > 0 else { return .zero }
        let base = (count / 2) * 3
        return Point3(x: Double(polyline.points[base]), y: Double(polyline.points[base + 1]), z: Double(polyline.points[base + 2]))
    }

    func exportSTEP() throws -> URL {
        guard let currentShape else { throw ExportError.noShape }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Model.step")
        try currentShape.exportSTEP(to: url.path)
        return url
    }

    func exportSTL() throws -> URL {
        guard let currentShape else { throw ExportError.noShape }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Model.stl")
        try currentShape.exportSTL(to: url.path, deflection: 0.1)
        return url
    }

    enum ExportError: Error, CustomStringConvertible {
        case noShape
        var description: String { "no valid shape to export yet" }
    }

    private static func autosave(_ document: Document) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted] // SS3.5
        guard let data = try? encoder.encode(document) else { return }
        try? data.write(to: autosaveURL, options: .atomic)
    }

    /// Restores the full `Document` (every feature, every sketch) -- unlike
    /// Phases 1-4, which only restored two scalar params, Phase 5's feature
    /// timeline has nothing simpler than the real document to restore from.
    private static func loadAutosaveDocument() -> Document? {
        guard let data = try? Data(contentsOf: autosaveURL) else { return nil }
        return try? JSONDecoder().decode(Document.self, from: data)
    }
}
