import Foundation
import CadKernel

/// App state for the box+fillet UI, now wired through Phase 2's real
/// `Document`/`Evaluator`/`DocumentHistory` stack instead of Phase 1's
/// rebuild-the-whole-chain-synchronously shortcut. The UI itself is
/// unchanged (still just box size + fillet radius, per SS7.5) -- extrude/
/// revolve/boolean etc. have no UI yet since there's nothing to drive them
/// (sketches are Phase 4).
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

    private var currentShape: Shape?
    private let boxID: NodeID
    private let filletID: NodeID
    private let evaluator = Evaluator()
    private let history: DocumentHistory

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
        if case .box(_, let size, _)? = history.current.node(boxID)?.operation {
            boxSize = size
        }
        if case .fillet(_, let radius)? = history.current.node(filletID)?.operation {
            filletRadius = radius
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
        let filletID = filletID
        Task {
            let result = await evaluator.evaluate(doc)
            switch result.shapes[filletID] {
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
                self.errorMessage = "evaluation produced no result for the fillet node"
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
