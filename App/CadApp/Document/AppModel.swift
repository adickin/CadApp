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

    /// One freestanding body (a primitive or a sketch extrude/revolve) not
    /// yet consumed by a boolean -- ROADMAP.md Phase 5's scope decision:
    /// exactly one at a time, never itself further filleted/chamfered before
    /// being merged in. Generalizes Phase 4's single-slot `extrudeNodeID`
    /// overlay to any primitive/sketch kind.
    @Published var stagedBody: FeatureStep?

    /// Toggled by `togglePreviewStagedBody()` to look at the staged body
    /// alone before combining it -- a *display-only* switch (see
    /// `runEvaluation`/`togglePreviewStagedBody`), never committed to
    /// `DocumentHistory`/autosave, so flipping it back and forth never
    /// creates undo entries.
    @Published var isPreviewingStagedBody = false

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
    @Published var extrudeDistance: Double = 10
    @Published var revolveAngle: Double = 360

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
    @Published var selectedSketchEntity: SketchEntityID?
    @Published var dimensionValue: Double = 0

    private var currentShape: Shape?
    private let evaluator = Evaluator()
    private let history: DocumentHistory

    private var activeSketch: Sketch?
    private var solvedSketch: SolvedSketch?
    private var strokeStart: Point2?

    /// Every sketch referenced by any extrude/revolve feature or the staged
    /// body -- folded into `Document.sketches` by `makeDocument`, same side
    /// table `Document` itself already has (SS3.1).
    private var sketches: [SketchID: Sketch] = [:]

    /// Set by `editSketchFeature`: which existing feature/staged-body node
    /// (and its `SketchID`) `commitSketchOperation()` should update in place
    /// rather than append as new. `SketchID` is tracked separately since a
    /// brand-new (not-yet-committed) sketch has no home node yet.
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

    /// The active sketch's plane in world space, for `MetalView`'s raw-touch
    /// unprojection (SS7.2) -- always `worldXY` in v1 (SS15 #5: no custom-
    /// datum-picking UX), exposed as a plain `Datum` value so the input
    /// layer doesn't need to resolve `DatumID`s itself.
    var sketchDatum: Datum? {
        guard let activeSketch else { return nil }
        return BuiltInDatum.all[activeSketch.datum]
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
    private static let entitySelectionRadius: Double = 3.0 // mm, sketch-plane

    init() {
        // Every stored property must be set before `self` can be used --
        // including *reading back* a property already assigned earlier in
        // this initializer, since Swift only unlocks full `self` access once
        // every stored property (here, `history` is the last one) has a
        // value. Hence building everything from local `let`s first, the same
        // pattern every prior phase's `init()` has used.
        let initialFeatures: [FeatureStep]
        let initialSketches: [SketchID: Sketch]
        let initialStagedBody: FeatureStep?

        if let restoredDocument = Self.loadAutosaveDocument() {
            let linearized = FeatureTimeline.linearize(restoredDocument)
            let chainIDs = Set(linearized.map(\.nodeID))
            initialFeatures = linearized.isEmpty ? Self.defaultFeatures() : linearized
            initialSketches = restoredDocument.sketches
            initialStagedBody = Self.findOrphanNode(in: restoredDocument, excluding: chainIDs)
        } else {
            initialFeatures = Self.defaultFeatures()
            initialSketches = [:]
            initialStagedBody = nil
        }

        let seedDocument = Self.makeDocument(
            features: initialFeatures, sketches: initialSketches, stagedBody: initialStagedBody,
            displayNodeID: initialFeatures.last?.nodeID
        )

        self.features = initialFeatures
        self.sketches = initialSketches
        self.stagedBody = initialStagedBody
        self.history = DocumentHistory(initial: seedDocument)

        evaluateAndAutosave()
    }

    /// The canonical document `DocumentHistory`/autosave track -- always
    /// rooted at the tip (`features.last`), never the staged body (see
    /// `isPreviewingStagedBody`'s doc comment for why preview stays out of
    /// this).
    private var document: Document {
        Self.makeDocument(features: features, sketches: sketches, stagedBody: stagedBody, displayNodeID: features.last?.nodeID)
    }

    private static func makeDocument(
        features: [FeatureStep], sketches: [SketchID: Sketch],
        stagedBody: FeatureStep?, displayNodeID: NodeID?
    ) -> Document {
        var doc = Document()
        doc.sketches = sketches
        for step in features {
            doc.nodes[step.nodeID] = Node(id: step.nodeID, operation: step.operation)
        }
        if let stagedBody {
            doc.nodes[stagedBody.nodeID] = Node(id: stagedBody.nodeID, operation: stagedBody.operation)
        }
        doc.roots = displayNodeID.map { [$0] } ?? []
        return doc
    }

    private static func defaultFeatures() -> [FeatureStep] {
        let boxID = NodeID()
        let filletID = NodeID()
        return [
            FeatureStep(nodeID: boxID, operation: .box(origin: .zero, size: Vector3(x: 40, y: 30, z: 20), datum: BuiltInDatum.worldXY)),
            FeatureStep(nodeID: filletID, operation: .fillet(junction: .selection(node: boxID, filter: .all), radius: 3)),
        ]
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
        isPreviewingStagedBody = false // any structural edit drops back to the normal (tip) display
        evaluateAndAutosave()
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
        let chainIDs = Set(linearized.map(\.nodeID))
        features = linearized
        sketches = doc.sketches
        stagedBody = Self.findOrphanNode(in: doc, excluding: chainIDs)
        isPreviewingStagedBody = false
        selectedSketchEntity = nil
    }

    /// A staged body's node sits in `Document.nodes` without being a root
    /// and without being referenced by anything else (it hasn't been
    /// combined in yet) -- the one node left over once the linearized chain
    /// is excluded. At most one can exist (Phase 5's "one staged body at a
    /// time" scope), so the first leftover found is it.
    private static func findOrphanNode(in document: Document, excluding chainIDs: Set<NodeID>) -> FeatureStep? {
        for (id, node) in document.nodes where !chainIDs.contains(id) {
            return FeatureStep(nodeID: id, operation: node.operation)
        }
        return nil
    }

    private func evaluateAndAutosave() {
        let doc = history.current
        Self.autosave(doc)

        guard let displayNodeID = features.last?.nodeID else {
            currentShape = nil
            mesh = nil
            edges = nil
            evaluationErrors = [:]
            evaluationDiagnostics = [:]
            return
        }
        runEvaluation(on: doc, displaying: displayNodeID)
    }

    /// Shared by the normal (autosaved, tip-rooted) path and
    /// `togglePreviewStagedBody`'s scoped, non-autosaved preview.
    private func runEvaluation(on doc: Document, displaying displayNodeID: NodeID) {
        // Evaluation runs off the main thread (SS4.6) via actor isolation;
        // the last-good mesh stays on screen (SS8.1) until this lands.
        let evaluator = evaluator
        Task {
            let result = await evaluator.evaluate(doc)
            self.evaluationErrors = result.shapes.compactMapValues {
                if case .failure(let error) = $0 { return "\(error)" }
                return nil
            }
            self.evaluationDiagnostics = result.diagnostics

            switch result.shapes[displayNodeID] {
            case .success(let shape):
                self.currentShape = shape
                self.retessellate(shape, deflection: self.currentDeflection)
            case .failure, nil:
                // Never lose the user's work (SS8.1): keep the last-good
                // shape/mesh on screen and surface the failure via
                // `evaluationErrors` instead of clearing the view.
                break
            }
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
    private func retessellate(_ shape: Shape, deflection: Double) {
        guard !isRetessellating else { return }
        isRetessellating = true
        Task.detached(priority: .userInitiated) {
            let mesh = try? shape.tessellated(deflection: deflection)
            let edges = try? shape.edgePolylines(deflection: deflection)
            await MainActor.run {
                self.isRetessellating = false
                guard let mesh, let edges else {
                    return
                }
                self.mesh = mesh
                self.edges = edges
            }
        }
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
        guard let currentShape else { return }
        retessellate(currentShape, deflection: deflection)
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

    private func appendAsTipOrStaged(_ operation: CadKernel.Operation) {
        let step = FeatureStep(nodeID: NodeID(), operation: operation)
        if features.isEmpty {
            features = [step]
        } else {
            stagedBody = step
        }
        reevaluate()
    }

    /// Only enabled (per `ContentView`) when both a tip and a staged body
    /// exist. Consumes the staged body into one new boolean feature.
    func combineWithStagedBody(_ op: BooleanOp) {
        guard let tip = features.last, let stagedBody else { return }
        features.append(FeatureStep(nodeID: NodeID(), operation: .boolean(op: op, target: tip.nodeID, tool: stagedBody.nodeID)))
        self.stagedBody = nil
        reevaluate()
    }

    func discardStagedBody() {
        stagedBody = nil
        reevaluate()
    }

    /// Looks at the staged body alone, without touching undo history or
    /// autosave (see `isPreviewingStagedBody`'s doc comment) -- lets the
    /// user confirm what they're about to combine in before committing to
    /// it.
    func togglePreviewStagedBody() {
        guard let stagedBody else { return }
        isPreviewingStagedBody.toggle()
        if isPreviewingStagedBody {
            let previewDocument = Self.makeDocument(
                features: features, sketches: sketches, stagedBody: stagedBody, displayNodeID: stagedBody.nodeID
            )
            runEvaluation(on: previewDocument, displaying: stagedBody.nodeID)
        } else {
            evaluateAndAutosave()
        }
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
        guard !features.isEmpty else { return }
        features.removeLast()
        reevaluate()
    }

    // MARK: - Phase 4/5: sketching

    /// Starts a new sketch on the world-XY plane (SS15 #5: no custom-datum
    /// UX in v1) and selects the line tool. Any previous unfinished sketch
    /// (one the user never committed) is discarded.
    func beginSketch() {
        activeSketch = Sketch(datum: BuiltInDatum.worldXY)
        solvedSketch = nil
        strokeStart = nil
        sketchErrorMessage = nil
        editingNodeID = nil
        editingSketchID = nil
        selectedSketchEntity = nil
        dimensionConstraints = [:]
        sketchOpMode = .extrude
        toolMode = .line
        updateSketchRenderGeometry()
    }

    /// Re-opens an already-committed extrude/revolve feature's sketch for
    /// editing (Phase 5: "there's no good way to sketch something out and
    /// then resize it" -- this, plus dimensioning below, is the fix).
    /// Downstream features re-evaluate against the edited profile once
    /// `commitSketchOperation()` re-commits, off the same memoized
    /// `Evaluator` cache as any other edit.
    func editSketchFeature(_ step: FeatureStep) {
        let sketchID: SketchID
        switch step.operation {
        case .extrude(let id, let distance, _):
            sketchID = id
            extrudeDistance = distance
            sketchOpMode = .extrude
        case .revolve(let id, _, let angle):
            sketchID = id
            revolveAngle = angle
            sketchOpMode = .revolve
        default:
            return // only sketch-based features are re-editable this phase
        }
        guard let sketch = sketches[sketchID] else { return }

        activeSketch = sketch
        editingNodeID = step.nodeID
        editingSketchID = sketchID
        selectedSketchEntity = nil
        dimensionConstraints = [:]
        sketchErrorMessage = nil
        toolMode = .line
        resolveActiveSketch()
    }

    func cancelSketch() {
        activeSketch = nil
        solvedSketch = nil
        strokeStart = nil
        sketchErrorMessage = nil
        editingNodeID = nil
        editingSketchID = nil
        selectedSketchEntity = nil
        dimensionConstraints = [:]
        toolMode = .none
        sketchPolylines = []
    }

    func selectTool(_ mode: ToolMode) {
        guard activeSketch != nil else { return }
        toolMode = mode
    }

    /// Commits the active sketch as an extrude or revolve feature
    /// (`sketchOpMode`) -- either updating the feature/staged-body being
    /// edited (`editingNodeID`) in place, or appending a new one (tip if
    /// none exists yet, else staged).
    func commitSketchOperation() {
        guard let sketch = activeSketch, !sketch.entities.isEmpty else { return }
        let sketchID = editingSketchID ?? SketchID()
        sketches[sketchID] = sketch

        let operation: CadKernel.Operation
        switch sketchOpMode {
        case .extrude:
            operation = .extrude(sketch: sketchID, distance: extrudeDistance, direction: .positive)
        case .revolve:
            operation = .revolve(sketch: sketchID, axis: .datum(BuiltInDatum.worldXY), angle: revolveAngle)
        }

        if let editingNodeID, let index = features.firstIndex(where: { $0.nodeID == editingNodeID }) {
            features[index].operation = operation
        } else if let editingNodeID, stagedBody?.nodeID == editingNodeID {
            stagedBody?.operation = operation
        } else if features.isEmpty {
            features = [FeatureStep(nodeID: NodeID(), operation: operation)]
        } else {
            stagedBody = FeatureStep(nodeID: NodeID(), operation: operation)
        }

        cancelSketch()
        reevaluate()
    }

    /// Called from `MetalView`'s raw-touch plumbing (SS7.2) with a point
    /// already un-projected onto the sketch plane and expressed in the
    /// sketch's own local 2D coordinates (`Datum.localCoordinates(of:)`).
    func sketchTouchBegan(_ point: Point2) {
        guard activeSketch != nil, toolMode != .none else { return }
        strokeStart = point
        updateLivePreview(current: point)
    }

    func sketchTouchMoved(_ point: Point2) {
        guard strokeStart != nil else { return }
        updateLivePreview(current: point)
    }

    /// A touch that barely moved is a tap, not a drag -- Phase 5 repurposes
    /// that (previously silently-discarded, see the old
    /// `start.distance(to: end) > 1e-6` guard) into "select the nearest
    /// existing entity for dimensioning" instead of drawing a new one.
    func sketchTouchEnded(_ point: Point2) {
        defer { strokeStart = nil }
        guard let strokeStart, var sketch = activeSketch, toolMode != .none else { return }

        guard strokeStart.distance(to: point) > Self.tapVsDragThreshold else {
            selectNearestEntity(near: point)
            updateSketchRenderGeometry()
            return
        }

        commitEntity(into: &sketch, start: strokeStart, end: point)
        activeSketch = sketch
        resolveActiveSketch()
    }

    func sketchTouchCancelled() {
        strokeStart = nil
        updateSketchRenderGeometry()
    }

    /// SS5.1 entities from a single start->end drag. Line/circle also run
    /// SS5.4 inference against the sketch's existing geometry and
    /// auto-accept every match (SS5.4 describes ghosted glyphs the user can
    /// reject via shake/tap; this v1 slice commits on lift only -- see
    /// ROADMAP.md's Phase 4 follow-ups). Rectangle already gets its own
    /// horizontal/vertical constraints from `SketchConstructionHelpers`, so
    /// it doesn't run inference separately.
    private func commitEntity(into sketch: inout Sketch, start: Point2, end: Point2) {
        switch toolMode {
        case .none:
            return

        case .line:
            guard start.distance(to: end) > 1e-6 else { return }
            let p1 = sketch.addPoint(start)
            let p2 = sketch.addPoint(end)
            let entity = SketchEntity.line(p1: p1, p2: p2)
            let entityID = sketch.addEntity(entity)
            for hint in SketchInference.inferConstraints(for: entity, newEntityID: entityID, in: sketch) {
                sketch.addConstraint(hint.constraint)
            }

        case .rectangle:
            let width = abs(end.x - start.x)
            let height = abs(end.y - start.y)
            guard width > 1e-6, height > 1e-6 else { return }
            let corner = Point2(x: min(start.x, end.x), y: min(start.y, end.y))
            SketchConstructionHelpers.rectangle(in: &sketch, corner: corner, width: width, height: height)

        case .circle:
            let radius = start.distance(to: end)
            guard radius > 1e-6 else { return }
            let center = sketch.addPoint(start)
            let entity = SketchEntity.circle(center: center, radius: radius)
            let entityID = sketch.addEntity(entity)
            for hint in SketchInference.inferConstraints(for: entity, newEntityID: entityID, in: sketch) {
                sketch.addConstraint(hint.constraint)
            }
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

    // MARK: - Phase 5: sketch entity selection + dimensioning

    /// Finds the nearest committed entity (line/circle/arc) to `point`
    /// within `entitySelectionRadius`, selects it, and seeds `dimensionValue`
    /// with its current solved length/radius -- the "sketch it roughly,
    /// then type an exact number" fix.
    private func selectNearestEntity(near point: Point2) {
        guard let sketch = activeSketch else { return }
        func position(_ id: SketchPointID) -> Point2? { solvedSketch?.points[id] ?? sketch.points[id] }

        var best: (id: SketchEntityID, distance: Double)?
        for (id, entity) in sketch.entities {
            let distance: Double
            switch entity {
            case .line(let p1, let p2):
                guard let a = position(p1), let b = position(p2) else { continue }
                distance = Self.distance(from: point, toSegment: a, b)
            case .circle(let center, let radius):
                guard let c = position(center) else { continue }
                distance = abs(point.distance(to: c) - (solvedSketch?.radii[id] ?? radius))
            case .arc(let center, let radius, _, _):
                guard let c = position(center) else { continue }
                distance = abs(point.distance(to: c) - (solvedSketch?.radii[id] ?? radius))
            }
            if distance <= Self.entitySelectionRadius, best == nil || distance < best!.distance {
                best = (id, distance)
            }
        }

        selectedSketchEntity = best?.id
        guard let id = best?.id, let entity = sketch.entities[id] else { return }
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
    private func updateLivePreview(current: Point2) {
        guard let strokeStart else { return }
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
        switch pick {
        case .face(let index):
            selectionLabel = "Face \(index)"
        case .edge(let index):
            selectionLabel = "Edge \(index)"
            if edgeSelectionMode == .tapToSelect, !isPreviewingStagedBody,
               let polyline = edges?.polylines.first(where: { $0.edgeIndex == index }) {
                pickedEdgePoint = Self.midpoint(of: polyline)
            }
        case nil:
            selectionLabel = nil
        }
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
