import Foundation
import simd
import CadKernel

/// ROADMAP.md Phase U2: what the Outliner and History sidebars list, the
/// view controls' scene bounds, and construction planes.
extension AppModel {
    // MARK: - Scene bounds and framing

    /// The box around every visible body, from the last evaluation.
    var sceneBounds: SceneBounds? {
        let boxes = doc.visibleBodies.compactMap { evaluatedBounds[$0.head] }
        guard var lo = boxes.first?.min, var hi = boxes.first?.max else { return nil }
        for box in boxes.dropFirst() {
            lo = Point3(x: min(lo.x, box.min.x), y: min(lo.y, box.min.y), z: min(lo.z, box.min.z))
            hi = Point3(x: max(hi.x, box.max.x), y: max(hi.y, box.max.y), z: max(hi.z, box.max.z))
        }
        return SceneBounds(min: lo, max: hi)
    }

    func bounds(of body: BodySummary) -> SceneBounds? {
        evaluatedBounds[body.head]
    }

    func showStandardView(_ view: StandardView) { camera.perform?(.standard(view, bounds: sceneBounds)) }
    func goHome() { camera.perform?(.standard(.iso, bounds: sceneBounds)) }
    func zoomTo(_ body: BodySummary) { camera.perform?(.fit(bounds(of: body))) }
    func setOrthographic(_ on: Bool) { camera.perform?(.setOrthographic(on)) }

    /// Frames the model the first time there is one to frame -- on launch with
    /// a saved document, or when the first body appears -- so it starts in the
    /// middle of the screen at a sensible size. Called after each evaluation.
    func frameFirstModelIfNeeded() {
        let visible = !doc.visibleBodies.isEmpty
        defer { hadVisibleModel = visible }
        guard visible, !hadVisibleModel, let bounds = sceneBounds else { return }
        camera.perform?(.fit(bounds))
    }

    // MARK: - Outliner rows

    struct SketchRow: Identifiable {
        let id: SketchID
        let name: String
        /// Not yet extruded or revolved.
        let isProfile: Bool
        let entityCount: Int
        /// The extrude/revolve built from it, for re-editing.
        let usedBy: FeatureStep?
    }

    var sketchRows: [SketchRow] {
        doc.orderedSketchIDs.enumerated().compactMap { index, id in
            guard let sketch = sketches[id] else { return nil }
            let user = doc.historySteps.lazy.compactMap { node -> FeatureStep? in
                guard let op = self.doc.nodes[node]?.operation, op.referencedSketchID == id else { return nil }
                return FeatureStep(nodeID: node, operation: op)
            }.first
            return SketchRow(id: id, name: "Sketch \(index + 1)", isProfile: user == nil,
                             entityCount: sketch.entities.count, usedBy: user)
        }
    }

    struct PlaneRow: Identifiable {
        let id: DatumID
        let name: String
        let isBuiltIn: Bool
        let canDelete: Bool
    }

    var planeRows: [PlaneRow] {
        Document.builtInPlanes.map { PlaneRow(id: $0.id, name: $0.name, isBuiltIn: true, canDelete: false) }
            + doc.userPlanes.map { id in
                PlaneRow(id: id, name: doc.planeName(id), isBuiltIn: false, canDelete: doc.sketches(onPlane: id).isEmpty)
            }
    }

    func togglePlaneSelection(_ id: DatumID) {
        guard !activeSketchIsPresent else { return }
        // Mirror and Pattern take a plane as their plane or axis (U12).
        if activeTool == .mirror {
            mirrorTap(.plane(id))
            return
        }
        if activeTool == .pattern {
            patternTap(.plane(id))
            return
        }
        selection.tap(.plane(id))
    }

    func isSelected(plane id: DatumID) -> Bool { selection.planes.contains(id) }

    // MARK: - History rows (U7 makes them editable)

    struct HistoryRow: Identifiable {
        let step: FeatureStep
        let index: Int
        /// The body the step belongs to now (a boolean's tool is inside its target).
        let bodyName: String?
        var id: NodeID { step.nodeID }
    }

    var historyRows: [HistoryRow] {
        doc.historySteps.enumerated().compactMap { index, id in
            guard let node = doc.nodes[id] else { return nil }
            return HistoryRow(step: FeatureStep(nodeID: id, operation: node.operation), index: index + 1,
                              bodyName: doc.body(containing: id)?.name)
        }
    }

    // MARK: - Construction planes (ROADMAP.md Phase U2)

    /// Adds a plane parallel to the selected flat face or plane (else world
    /// XY), `newPlaneOffset` mm along its normal.
    func addConstructionPlane() {
        let id = doc.addPlane(planeToolBase.offsetAlongNormal(by: newPlaneOffset))
        selection.set([.plane(id)])
        interaction.send(.endTool)
        reevaluate()
    }

    /// What the Plane tool will offset from, for its panel.
    var planeToolBaseDescription: String {
        if selectedFace != nil { return "the selected face" }
        if let id = selection.planes.first { return doc.planeName(id) }
        return "Top (XY)"
    }

    func deletePlane(_ id: DatumID) {
        guard doc.removePlane(id) else { return }
        selection.remove { $0 == .plane(id) }
        reevaluate()
    }

    func renamePlane(_ id: DatumID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        doc.renamePlane(id, to: trimmed)
        reevaluate()
    }

    /// Half the side of the square a construction plane is drawn as, mm.
    static let planeDisplayHalfSize: Double = 30

    /// Each user plane as a closed world-space square, for the renderer.
    var constructionPlaneOutlines: [(id: DatumID?, outline: [SIMD3<Float>], selected: Bool)] {
        // The Plane tool's plane-to-be (U8), drawn as selected.
        let preview = [planePreviewOutline, mirrorPlaneOutline, splitPlaneOutline].compactMap { $0 }.map { (id: DatumID?.none, outline: $0, selected: true) }
        return preview + doc.userPlanes.compactMap { id in
            // A plane in a hidden folder (U12) isn't drawn.
            guard let datum = doc.datums[id], !doc.isPlaneHiddenByFolder(id) else { return nil }
            let h = Self.planeDisplayHalfSize
            let corners = [Point2(x: -h, y: -h), Point2(x: h, y: -h), Point2(x: h, y: h), Point2(x: -h, y: h), Point2(x: -h, y: -h)]
            let outline = corners.map { p -> SIMD3<Float> in
                let w = datum.worldPoint(from: p)
                return SIMD3<Float>(Float(w.x), Float(w.y), Float(w.z))
            }
            return (id, outline, isSelected(plane: id))
        }
    }

    /// The user plane a screen ray hits within its drawn square, nearest
    /// first -- planes aren't in the pick buffer (they're outlines, not
    /// faces), so a tap that misses the model is tested against them.
    func plane(hitBy origin: SIMD3<Float>, direction: SIMD3<Float>) -> DatumID? {
        var best: (id: DatumID, t: Float)?
        for id in doc.userPlanes {
            guard let datum = doc.datums[id], !doc.isPlaneHiddenByFolder(id) else { continue }
            let n = SIMD3<Float>(Float(datum.normal.x), Float(datum.normal.y), Float(datum.normal.z))
            let o = SIMD3<Float>(Float(datum.origin.x), Float(datum.origin.y), Float(datum.origin.z))
            let denom = dot(direction, n)
            guard abs(denom) > 1e-6 else { continue }
            let t = dot(o - origin, n) / denom
            guard t > 0 else { continue }
            let hit = origin + direction * t
            let local = datum.localCoordinates(of: Point3(x: Double(hit.x), y: Double(hit.y), z: Double(hit.z)))
            let h = Self.planeDisplayHalfSize
            guard abs(local.x) <= h, abs(local.y) <= h else { continue }
            if best == nil || t < best!.t { best = (id, t) }
        }
        return best?.id
    }
}
