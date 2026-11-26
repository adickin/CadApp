import Foundation
import CadKernel

/// ROADMAP.md Phase U7: the History sidebar edits the model (UI design doc
/// SS9: "Selecting a step opens it again with its original settings, and
/// later steps are recomputed"). Everything downstream re-evaluates through
/// the memoised `Evaluator`, as any edit does.
extension AppModel {
    /// The step being edited, as it is now.
    var editingStep: FeatureStep? {
        guard let id = editingStepID, let node = doc.nodes[id] else { return nil }
        return FeatureStep(nodeID: id, operation: node.operation)
    }

    /// Tapping a step: an extrusion opens its editor and arrow (Phase 6e);
    /// any other step opens its settings in the tool panel. Tapping the open
    /// step again closes it.
    func openStep(_ id: NodeID) {
        guard !activeSketchIsPresent, let operation = doc.nodes[id]?.operation else { return }
        if activeTool != nil { endTool() }
        if case .extrude = operation {
            editingStepID = nil
            selectExtrude(selectedExtrudeID == id ? nil : id)
            return
        }
        selectExtrude(nil)
        editingStepID = editingStepID == id ? nil : id
        if editingStepID != nil { notePanelOpened() }
    }

    func closeStep() { editingStepID = nil }

    /// Replaces the open step's settings -- one undo step; later steps rebuild.
    func updateStep(_ operation: CadKernel.Operation) {
        guard let id = editingStepID, doc.nodes[id]?.operation != operation else { return }
        // A Move edited here carries measurements, face sketches and
        // references on it along, as the Move tool's edits do (U12).
        if case .transform(_, let matrix) = operation, matrix.isRigid, doc.replaceMove(of: id, with: matrix) {
            reevaluate()
            return
        }
        doc.replaceOperation(of: id, with: operation)
        reevaluate()
    }

    /// The step's number in History, for the panel's title.
    var editingStepNumber: Int? {
        editingStepID.flatMap { id in doc.historySteps.firstIndex(of: id).map { $0 + 1 } }
    }

    // MARK: - Relevance filter (⚠ prototype)

    /// With the filter on and a body selected (whole or through a face or
    /// edge), the steps that build that body; nil shows everything.
    var historyRelevance: Set<NodeID>? {
        guard historyFilterOn, let base = selection.bodies.first,
              let body = bodies.first(where: { $0.base == base }) else { return nil }
        return doc.steps(relevantTo: body.head)
    }
}
