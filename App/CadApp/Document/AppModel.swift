import Foundation
import CadKernel

/// Phase 1 app state: one box, one fillet, re-evaluated on every parameter
/// change (no memoized evaluator yet -- Phase 2). This is the tracer bullet's
/// "minimal document model" wired end to end: typed params -> Document ->
/// Evaluator -> Shape -> Mesh/export.
@MainActor
final class AppModel: ObservableObject {
    @Published var boxSize = Vector3(x: 40, y: 30, z: 20)
    @Published var filletRadius: Double = 3
    @Published var mesh: Mesh?
    @Published var errorMessage: String?

    private var currentShape: Shape?
    private let boxID = NodeID()
    private let filletID = NodeID()

    init() {
        reevaluate()
    }

    private var document: Document {
        let boxNode = Node(id: boxID, operation: .box(size: boxSize))
        let filletNode = Node(id: filletID, operation: .filletAllEdges(input: boxID, radius: filletRadius))
        return Document(nodes: [boxNode, filletNode], root: filletID)
    }

    func reevaluate() {
        do {
            let shape = try Evaluator.evaluateRoot(document)
            let mesh = try shape.tessellated(deflection: 0.1)
            currentShape = shape
            self.mesh = mesh
            errorMessage = nil
        } catch {
            // Never lose the user's work (cad-app-design.md SS8.1): keep the
            // last-good shape/mesh on screen and surface the failure instead
            // of clearing the view.
            errorMessage = "\(error)"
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
}
