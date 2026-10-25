import Foundation
import simd
import CadKernel

/// The plane Mirror reflects in (ROADMAP.md Phase U11): a world plane through
/// the origin, or a flat face or plane the user tapped.
enum MirrorPlane: Hashable {
    case yz, xz, xy
    case picked(origin: Point3, normal: Vector3)

    var plane: (origin: Point3, normal: Vector3) {
        switch self {
        case .yz: return (.zero, Vector3(x: 1, y: 0, z: 0))
        case .xz: return (.zero, Vector3(x: 0, y: 1, z: 0))
        case .xy: return (.zero, Vector3(x: 0, y: 0, z: 1))
        case .picked(let o, let n): return (o, n)
        }
    }
}

enum PatternKind: Equatable { case linear, circular }

/// ROADMAP.md Phase U11 (UI design doc SS6 Modify group: "Shell, ... Offset
/// Face, ... Mirror, Pattern"; SS8: section and saved views; SS9: folders).
/// Each modify tool makes one ordinary history step for its session and
/// updates that step while its panel stays open, like U8's Fillet.
extension AppModel {
    // MARK: - Mirror

    /// The body Mirror and Pattern act on: the one the selection is about.
    var modifyBody: BodySummary? {
        selection.bodies.count == 1 ? bodies.first { $0.base == selection.bodies[0] } : nil
    }

    /// A tap while Mirror is open: a flat face or a plane becomes the mirror
    /// plane (the body stays chosen); anything else picks the body.
    func mirrorTap(_ item: SelectionItem) {
        switch item {
        case .face(_, let point, let normal?) where modifyBody != nil:
            mirrorPlane = .picked(origin: point, normal: normal)
        case .plane(let id):
            if let datum = doc.datums[id] { mirrorPlane = .picked(origin: datum.origin, normal: datum.normal) }
        default:
            if let body = item.body { selection.set([.body(body)]) }
        }
    }

    func applyMirror() {
        guard let body = modifyBody else { return }
        let (origin, normal) = mirrorPlane.plane
        guard doc.appendStep(.mirror(node: body.head, origin: origin, normal: normal, keepOriginal: mirrorKeepOriginal)) != nil else { return }
        reevaluate()
        endTool()
    }

    /// The mirror plane drawn while Mirror is open.
    var mirrorPlaneOutline: [SIMD3<Float>]? {
        guard activeTool == .mirror else { return nil }
        let (origin, normal) = mirrorPlane.plane
        let datum = Datum(origin: origin, normal: normal)
        let h = sceneBounds.map { b in max(b.max.x - b.min.x, b.max.y - b.min.y, b.max.z - b.min.z) * 0.75 } ?? Self.planeDisplayHalfSize
        let centre: Point3
        if let b = modifyBody.flatMap({ bounds(of: $0) }) {
            centre = datum.projecting(Point3(x: (b.min.x + b.max.x) / 2, y: (b.min.y + b.max.y) / 2, z: (b.min.z + b.max.z) / 2))
        } else { centre = origin }
        let local = datum.localCoordinates(of: centre)
        return [(-h, -h), (h, -h), (h, h), (-h, h), (-h, -h)].map {
            f(datum.worldPoint(from: Point2(x: local.x + $0.0, y: local.y + $0.1)))
        }
    }

    // MARK: - Pattern

    var patternSpec: PatternSpec {
        var axis = [0.0, 0.0, 0.0]
        axis[patternAxis] = 1
        let v = Vector3(x: axis[0], y: axis[1], z: axis[2])
        switch patternKind {
        case .linear: return .linear(direction: v, spacing: patternSpacing, count: max(1, patternCount))
        case .circular: return .circular(origin: .zero, axis: v, count: max(1, patternCount), angle: patternAngle)
        }
    }

    var hasPatternSession: Bool { patternSessionNode.map { doc.nodes[$0] != nil } ?? false }

    /// Makes (or, while the tool stays open, re-makes) the pattern step.
    func applyPattern() {
        if let node = patternSessionNode, case .pattern(let input, _)? = doc.nodes[node]?.operation {
            doc.replaceOperation(of: node, with: .pattern(node: input, pattern: patternSpec))
        } else if let body = modifyBody {
            patternSessionNode = doc.appendStep(.pattern(node: body.head, pattern: patternSpec))
        } else {
            return
        }
        reevaluate()
    }

    /// A pattern setting changed: the step follows it, if one was made.
    func refreshPatternSession() {
        guard activeTool == .pattern, hasPatternSession, dragSnapshot == nil else { return }
        applyPattern()
    }

    /// The linear pattern's spacing glyph: on the second copy, along the axis.
    var patternSpacingHandle: DragHandleGeometry? {
        guard activeTool == .pattern, patternKind == .linear, let body = modifyBody else { return nil }
        let input: NodeID
        if let node = patternSessionNode, case .pattern(let i, _)? = doc.nodes[node]?.operation { input = i } else { input = body.head }
        guard let b = (try? evaluatedShapes[input]?.boundingBox()) ?? nil else { return nil }
        var axis = SIMD3<Float>(0, 0, 0)
        axis[patternAxis] = 1
        let centre = (f(b.min) + f(b.max)) / 2
        return DragHandleGeometry(kind: .patternSpacing, anchor: centre + axis * Float(patternSpacing), axis: axis,
                                  symmetric: false, outline: [f(b.min) + axis * Float(patternSpacing), f(b.max) + axis * Float(patternSpacing)],
                                  value: patternSpacing, minimum: 0.1)
    }

    // MARK: - Shell (⚠ spike)

    var hasShellSession: Bool { shellSessionNode.map { doc.nodes[$0] != nil } ?? false }

    /// Hollows the selected faces' body, open at those faces; while the tool
    /// stays open a new thickness re-makes the same step.
    func applyShell() {
        let faces = selection.faces
        if let node = shellSessionNode, case .shell(let input, let open, _)? = doc.nodes[node]?.operation {
            doc.replaceOperation(of: node, with: .shell(node: input, openFaces: open, thickness: shellThickness))
        } else {
            guard let base = faces.first?.body, let body = bodies.first(where: { $0.base == base }) else { return }
            let open = faces.filter { $0.body == base }.map { FacePoint(point: $0.point, normal: $0.normal) }
            shellSessionNode = doc.appendStep(.shell(node: body.head, openFaces: open, thickness: shellThickness))
        }
        reevaluate()
    }

    // MARK: - Offset Face

    /// The one selected face, flat or curved.
    var offsetFaceTarget: (base: NodeID, point: Point3, normal: Vector3?)? {
        guard selection.count == 1, case .face(let base, let point, let normal) = selection.items[0] else { return nil }
        return (base, point, normal)
    }

    var offsetFaceDistance: Double {
        guard let node = offsetFaceNode, case .offsetFace(_, _, _, let d)? = doc.nodes[node]?.operation else { return 0 }
        return d
    }

    /// The glyph on the face, along its normal there (into a hole's middle
    /// for a hole: out of the material is "out").
    var offsetFaceHandle: DragHandleGeometry? {
        guard activeTool == .offsetFace, let face = offsetFaceTarget,
              let body = bodies.first(where: { $0.base == face.base }) else { return nil }
        let input: NodeID
        if let node = offsetFaceNode, case .offsetFace(let i, _, _, _)? = doc.nodes[node]?.operation { input = i } else { input = body.head }
        var normal = face.normal
        if normal == nil, let shape = evaluatedShapes[input],
           let index = try? shape.faceIndex(nearestTo: face.point, normal: nil) {
            normal = try? shape.faceNormal(at: index, near: face.point)
        }
        guard let n = normal else { return nil }
        return DragHandleGeometry(kind: .offsetFace, anchor: f(face.point), axis: simd_normalize(f(n)), symmetric: false,
                                  outline: [], value: offsetFaceDistance)
    }

    /// From the drag's snapshot: the session's step at `distance`, or a new one.
    func applyOffsetFace(_ distance: Double) {
        guard let face = offsetFaceTarget else { return }
        if let node = offsetFaceNode, case .offsetFace(let input, let p, let n, _)? = doc.nodes[node]?.operation {
            doc.replaceOperation(of: node, with: .offsetFace(node: input, point: p, normal: n, distance: distance))
        } else if abs(distance) >= Self.minExtrudeDistance, let body = bodies.first(where: { $0.base == face.base }) {
            offsetFaceNode = doc.appendStep(.offsetFace(node: body.head, point: face.point, normal: face.normal, distance: distance))
        }
    }

    /// The tool sessions end when their tool does, or their selection moves on.
    func endModifySessionsIfNeeded() {
        if activeTool != .pattern { patternSessionNode = nil }
        if activeTool != .shell { shellSessionNode = nil }
        if activeTool != .offsetFace { offsetFaceNode = nil }
        if let node = offsetFaceNode, doc.nodes[node] == nil || offsetFaceTarget == nil { offsetFaceNode = nil }
    }

    // MARK: - Folders (Outliner)

    /// "Group": the selected bodies into a new folder.
    func groupSelectedBodies() {
        let bases = selection.wholeBodies
        guard !bases.isEmpty else { return }
        doc.addFolder(containing: bases)
        reevaluate()
    }

    func renameFolder(_ id: FolderID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        doc.renameFolder(id, to: trimmed)
        reevaluate()
    }

    func setFolderHidden(_ hidden: Bool, _ id: FolderID) {
        doc.setFolderHidden(hidden, id)
        reevaluate()
    }

    func deleteFolder(_ id: FolderID) {
        doc.deleteFolder(id)
        reevaluate()
    }

    func move(_ body: BodySummary, toFolder folder: FolderID?) {
        doc.move(body: body.base, toFolder: folder)
        reevaluate()
    }

    // MARK: - Section view

    /// Section on: cut square to Z through the middle of the model; off.
    func toggleSection() {
        if section != nil {
            section = nil
            return
        }
        let b = sceneBounds
        section = SectionPlane(axis: 2, offset: b.map { ($0.min.z + $0.max.z) / 2 } ?? 0)
    }

    func setSectionAxis(_ axis: Int) {
        guard var s = section, s.axis != axis else { return }
        s.axis = axis
        if let b = sceneBounds {
            s.offset = ([b.min.x, b.min.y, b.min.z][axis] + [b.max.x, b.max.y, b.max.z][axis]) / 2
        }
        section = s
    }

    func flipSection() { section?.flipped.toggle() }

    /// The cut for the renderer: normal and offset.
    var sectionClip: SIMD4<Float>? {
        guard let s = section else { return nil }
        let n = s.normal
        return SIMD4<Float>(Float(n.x), Float(n.y), Float(n.z), Float(s.keepBelow))
    }

    /// The section plane's outline (drawn) and its offset glyph.
    var sectionOutline: [SIMD3<Float>]? {
        guard let s = section, let b = sceneBounds else { return nil }
        let pad = 0.1 * max(b.max.x - b.min.x, b.max.y - b.min.y, b.max.z - b.min.z) + 2
        var lo = [b.min.x - pad, b.min.y - pad, b.min.z - pad], hi = [b.max.x + pad, b.max.y + pad, b.max.z + pad]
        lo[s.axis] = s.offset; hi[s.axis] = s.offset
        let u = (s.axis + 1) % 3, v = (s.axis + 2) % 3
        func p(_ a: Double, _ c: Double) -> SIMD3<Float> {
            var q = lo
            q[u] = a; q[v] = c
            return SIMD3<Float>(Float(q[0]), Float(q[1]), Float(q[2]))
        }
        return [p(lo[u], lo[v]), p(hi[u], lo[v]), p(hi[u], hi[v]), p(lo[u], hi[v]), p(lo[u], lo[v])]
    }

    var sectionHandle: DragHandleGeometry? {
        guard let s = section, let outline = sectionOutline else { return nil }
        var axis = SIMD3<Float>(0, 0, 0)
        axis[s.axis] = 1
        let centre = outline.dropLast().reduce(SIMD3<Float>.zero, +) / 4
        return DragHandleGeometry(kind: .sectionOffset, anchor: centre, axis: axis, symmetric: false, outline: outline, value: s.offset)
    }

    // MARK: - Saved views

    /// Saves where the camera is (and the section) as a named view in the document.
    func saveCurrentView() {
        guard let c = camera.snapshot?() else { return }
        let view = SavedView(name: "View \(doc.savedViews.count + 1)",
                             target: Point3(x: Double(c.target.x), y: Double(c.target.y), z: Double(c.target.z)),
                             azimuth: Double(c.azimuth), elevation: Double(c.elevation), distance: Double(c.distance),
                             orthographic: c.isOrthographic, section: section)
        doc.savedViews.append(view)
        reevaluate()
    }

    func restoreView(_ id: UUID) {
        guard let view = doc.savedViews.first(where: { $0.id == id }) else { return }
        var c = Camera()
        c.target = SIMD3<Float>(Float(view.target.x), Float(view.target.y), Float(view.target.z))
        c.azimuth = Float(view.azimuth)
        c.elevation = Float(view.elevation)
        c.distance = Float(view.distance)
        c.isOrthographic = view.orthographic
        camera.perform?(.restore(c))
        section = view.section
    }

    func deleteView(_ id: UUID) {
        doc.savedViews.removeAll { $0.id == id }
        reevaluate()
    }

    func renameView(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let i = doc.savedViews.firstIndex(where: { $0.id == id }) else { return }
        doc.savedViews[i].name = trimmed
        reevaluate()
    }

    // MARK: - Mirror in a sketch

    /// Mirrors the selected sketch geometry about the last selected line.
    func mirrorSketchSelection() {
        guard var sketch = activeSketch, let solved = solvedSketch else { return }
        let lines = selection.entities.filter { if case .line? = sketch.entities[$0] { return true } else { return false } }
        guard let axis = lines.last, case .line(let p1, let p2)? = sketch.entities[axis],
              let a = solved.points[p1], let b = solved.points[p2] else { return }
        let others = selection.entities.filter { $0 != axis }
        guard !others.isEmpty else { return }
        let copies = sketch.mirrorEntities(others, solved: solved, aboutLineThrough: a, b)
        guard applySketchEdit(sketch) else { return }
        selection.set(copies.compactMap { id in sketch.entities[id].map { .sketchEntity(id, $0.selectionShape) } })
    }
}
