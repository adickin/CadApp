import Foundation
import simd
import CadKernel

/// ROADMAP.md Phase 4: which sketch/select tool (if any) is active. Drives
/// the SS7.6 mode switch -- no active tool -> one finger orbits (unchanged
/// Phase 1 behavior); an active tool -> one finger (or a Pencil touch,
/// always, per SS7.1) draws, camera navigation moves to two-finger
/// gestures. `.select` isn't its own case: tapping to pick already works
/// whenever `toolMode == .none` (Phase 3), and per-entity sketch
/// selection/constraint-editing is Phase 5 "full operations" scope, same as
/// how B-Rep picking isn't wired to a document mutation yet either.
enum ToolMode: Equatable {
    case none
    case line
    case rectangle
    case circle
}

/// App state for the box+fillet UI, now wired through Phase 2's real
/// `Document`/`Evaluator`/`DocumentHistory` stack instead of Phase 1's
/// rebuild-the-whole-chain-synchronously shortcut. Phase 4 adds an
/// interactive sketch tool (line/rectangle/circle, SS5.1) that can be
/// extruded into a second, independent document root shown *instead of*
/// the box+fillet chain while present (see `displayNodeID`) -- the box
/// fields stay live/editable underneath so "Clear Extrusion" always has
/// something to fall back to.
@MainActor
final class AppModel: ObservableObject {
    @Published var boxSize: Vector3
    @Published var filletRadius: Double
    @Published var mesh: Mesh?
    @Published var edges: EdgePolylines?
    @Published var errorMessage: String?
    @Published var canUndo = false
    @Published var canRedo = false
    @Published var selectionLabel: String?

    @Published var toolMode: ToolMode = .none
    @Published var sketchErrorMessage: String?
    @Published var sketchPolylines: [[SIMD3<Float>]] = []
    @Published var extrudeDistance: Double = 10
    @Published var hasExtrudedSketch = false

    private var currentShape: Shape?
    private let boxID: NodeID
    private let filletID: NodeID
    private let evaluator = Evaluator()
    private let history: DocumentHistory

    // MARK: - Phase 4: sketching

    private var activeSketch: Sketch?
    private var solvedSketch: SolvedSketch?
    private var strokeStart: Point2?

    private var extrudeNodeID: NodeID?
    private var extrudedSketchID: SketchID?
    private var extrudedSketch: Sketch?

    /// Which node's evaluated shape is displayed -- the extrude node once
    /// one exists, otherwise the original box+fillet chain.
    private var displayNodeID: NodeID { extrudeNodeID ?? filletID }

    /// The active sketch's plane in world space, for `MetalView`'s raw-touch
    /// unprojection (SS7.2) -- always `worldXY` in v1 (SS15 #5: no custom-
    /// datum-picking UX), exposed as a plain `Datum` value so the input
    /// layer doesn't need to resolve `DatumID`s itself.
    var sketchDatum: Datum? {
        guard let activeSketch else { return nil }
        return BuiltInDatum.all[activeSketch.datum]
    }

    /// Not `@Published` itself -- every path that changes `activeSketch`
    /// also changes `toolMode` (`beginSketch`/`cancelSketch`), which is,
    /// so SwiftUI still re-renders views reading this at the right times.
    var activeSketchIsPresent: Bool { activeSketch != nil }

    /// Deflection driving both `mesh` and `edges`, adapted to camera
    /// distance (cad-app-design.md SS6.2 "adaptive deflection") by
    /// `updateAdaptiveTessellation`. Starts at Phase 1/2's fixed 0.1mm.
    private var currentDeflection: Double = 0.1
    private var isRetessellating = false

    private static let autosaveURL = FileManager.default
        .urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Autosave.icad")

    init() {
        let restored = Self.loadAutosave()
        let initialSize = restored?.size ?? Vector3(x: 40, y: 30, z: 20)
        let initialRadius = restored?.radius ?? 3

        let boxID = NodeID()
        let filletID = NodeID()
        let boxNode = Node(id: boxID, operation: .box(origin: .zero, size: initialSize, datum: BuiltInDatum.worldXY))
        let filletNode = Node(id: filletID, operation: .fillet(junction: .selection(node: boxID, filter: .all), radius: initialRadius))
        var document = Document()
        document.add(boxNode, addAsRoot: false)
        document.add(filletNode)

        // Every stored property must be set before `self` can be used
        // (including reading properties already assigned above) -- hence
        // building everything from local `let`s first.
        self.boxID = boxID
        self.filletID = filletID
        self.boxSize = initialSize
        self.filletRadius = initialRadius
        self.history = DocumentHistory(initial: document)

        reevaluate()
    }

    private var document: Document {
        let boxNode = Node(id: boxID, operation: .box(origin: .zero, size: boxSize, datum: BuiltInDatum.worldXY))
        let filletNode = Node(id: filletID, operation: .fillet(junction: .selection(node: boxID, filter: .all), radius: filletRadius))
        var doc = Document()
        doc.add(boxNode, addAsRoot: false)
        doc.add(filletNode)

        if let extrudeNodeID, let extrudedSketchID, let extrudedSketch {
            doc.sketches[extrudedSketchID] = extrudedSketch
            let extrudeNode = Node(
                id: extrudeNodeID,
                operation: .extrude(sketch: extrudedSketchID, distance: extrudeDistance, direction: .positive)
            )
            doc.add(extrudeNode)
        }
        return doc
    }

    /// Call after a parameter field changes. Commits one undo entry per
    /// call -- cad-app-design.md SS10's "coalesce drag operations into a
    /// single undo entry" is about gesture-driven params, which don't exist
    /// until sketching (Phase 4+); a typed field's own commit is already
    /// the right undo granularity here, not a shortcut around coalescing.
    func reevaluate() {
        history.commit(document)
        canUndo = history.canUndo
        canRedo = history.canRedo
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
        if case .box(_, let size, _)? = doc.node(boxID)?.operation {
            boxSize = size
        }
        if case .fillet(_, let radius)? = doc.node(filletID)?.operation {
            filletRadius = radius
        }

        // Undo/redo can step across the extrude node's creation/removal
        // (both go through `reevaluate()` -> `history.commit`, same as any
        // other edit) -- re-derive extrude-related state from whatever
        // `history.current` actually contains rather than trusting whatever
        // this instance's fields said before the undo/redo.
        if let extrudeNode = doc.nodes.values.first(where: {
            if case .extrude = $0.operation { return true }; return false
        }), case .extrude(let sketchID, let distance, _) = extrudeNode.operation {
            extrudeNodeID = extrudeNode.id
            extrudedSketchID = sketchID
            extrudedSketch = doc.sketches[sketchID]
            extrudeDistance = distance
            hasExtrudedSketch = true
        } else {
            extrudeNodeID = nil
            extrudedSketchID = nil
            extrudedSketch = nil
            hasExtrudedSketch = false
        }
    }

    private func evaluateAndAutosave() {
        let doc = history.current
        Self.autosave(doc)

        // Evaluation runs off the main thread (SS4.6) via actor isolation;
        // the last-good mesh stays on screen (SS8.1) until this lands.
        // Known simplification: rapid successive edits can, in principle,
        // have an older evaluation's result land after a newer one's --
        // not addressed here (no request-generation tracking yet), since
        // Phase 1 had no async evaluation at all to race in the first
        // place. Worth revisiting once Phase 4's live drag feedback makes
        // this a real (not just theoretical) UI-flicker risk.
        let evaluator = evaluator
        let displayNodeID = displayNodeID
        Task {
            let result = await evaluator.evaluate(doc)
            switch result.shapes[displayNodeID] {
            case .success(let shape):
                self.currentShape = shape
                self.retessellate(shape, deflection: self.currentDeflection)
                self.errorMessage = nil
            case .failure(let error):
                // Never lose the user's work (SS8.1): keep the last-good
                // shape/mesh on screen and surface the failure instead of
                // clearing the view.
                self.errorMessage = "\(error)"
            case nil:
                self.errorMessage = "evaluation produced no result for the displayed node"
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
    /// mesh up to wherever the camera ends up, same simplification as
    /// `evaluateAndAutosave`'s known-not-generation-tracked async race.
    private func retessellate(_ shape: Shape, deflection: Double) {
        guard !isRetessellating else { return }
        isRetessellating = true
        Task.detached(priority: .userInitiated) {
            let mesh = try? shape.tessellated(deflection: deflection)
            let edges = try? shape.edgePolylines(deflection: deflection)
            await MainActor.run {
                self.isRetessellating = false
                guard let mesh, let edges else {
                    // Never lose the user's work (SS8.1): a tessellation
                    // failure at a new deflection shouldn't blank the view
                    // -- keep whatever mesh/edges are already on screen.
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
    /// deflection" -- re-tessellate on significant zoom so curves stay
    /// smooth when zoomed into a fillet). Deflection scales with distance:
    /// zoomed out tolerates coarser (cheaper) triangulation, zoomed in
    /// needs finer. Clamped to a sane range and only actually
    /// re-tessellates on a >=20% relative change, so small camera nudges
    /// don't thrash the kernel.
    func updateAdaptiveTessellation(cameraDistance: Float) {
        let deflection = Double(min(max(cameraDistance * 0.0015, 0.02), 0.5))
        guard abs(deflection - currentDeflection) / currentDeflection > 0.2 else { return }
        currentDeflection = deflection
        guard let currentShape else { return }
        retessellate(currentShape, deflection: deflection)
    }

    // MARK: - Phase 4: sketching

    /// Starts a new sketch on the world-XY plane (SS15 #5: no custom-datum
    /// UX in v1) and selects the line tool. Any previous unfinished sketch
    /// (one the user never extruded) is discarded -- same one-sketch-at-a-
    /// time scope as the rest of this v1 slice.
    func beginSketch() {
        activeSketch = Sketch(datum: BuiltInDatum.worldXY)
        solvedSketch = nil
        strokeStart = nil
        sketchErrorMessage = nil
        toolMode = .line
        updateSketchRenderGeometry()
    }

    func cancelSketch() {
        activeSketch = nil
        solvedSketch = nil
        strokeStart = nil
        sketchErrorMessage = nil
        toolMode = .none
        sketchPolylines = []
    }

    func selectTool(_ mode: ToolMode) {
        guard activeSketch != nil else { return }
        toolMode = mode
    }

    /// Adds an `.extrude` node referencing the current sketch and switches
    /// the displayed shape to it (`displayNodeID`). The box+fillet chain
    /// stays in the document underneath, unevaluated for display purposes,
    /// so "Clear Extrusion" can switch back without losing those params.
    func extrudeActiveSketch() {
        guard let sketch = activeSketch, !sketch.entities.isEmpty else { return }
        extrudedSketch = sketch
        extrudedSketchID = extrudedSketchID ?? SketchID()
        extrudeNodeID = extrudeNodeID ?? NodeID()
        hasExtrudedSketch = true
        cancelSketch()
        reevaluate()
    }

    func clearExtrusion() {
        extrudeNodeID = nil
        extrudedSketchID = nil
        extrudedSketch = nil
        hasExtrudedSketch = false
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

    func sketchTouchEnded(_ point: Point2) {
        defer { strokeStart = nil }
        guard let strokeStart, var sketch = activeSketch, toolMode != .none else { return }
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

    /// A cheap, solve-free preview of the shape being dragged out, shown
    /// alongside the already-committed (solved) sketch geometry -- SS5.4's
    /// "ghosted... during the stroke," simplified to the shape itself
    /// rather than separate inference glyphs (see `commitEntity`'s doc
    /// comment on the v1 commit-on-lift simplification).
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

    func handlePick(_ pick: PickResult?) {
        switch pick {
        case .face(let index): selectionLabel = "Face \(index)"
        case .edge(let index): selectionLabel = "Edge \(index)"
        case nil: selectionLabel = nil
        }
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

    /// Restores only the *parameter values*, not node identity -- the
    /// current UI (two scalar fields) has nothing that depends on a
    /// NodeID surviving a relaunch, so a fresh `boxID`/`filletID` each
    /// launch is a fine simplification. Full Files.app-backed documents
    /// with real persistent identity are Phase 6 scope.
    private static func loadAutosave() -> (size: Vector3, radius: Double)? {
        guard let data = try? Data(contentsOf: autosaveURL),
              let document = try? JSONDecoder().decode(Document.self, from: data) else {
            return nil
        }
        var size: Vector3?
        var radius: Double?
        for node in document.nodes.values {
            if case .box(_, let s, _) = node.operation { size = s }
            if case .fillet(_, let r) = node.operation { radius = r }
        }
        guard let size, let radius else { return nil }
        return (size, radius)
    }
}
