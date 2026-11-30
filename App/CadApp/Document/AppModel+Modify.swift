import Foundation
import simd
import CadKernel

/// The plane Mirror reflects in (ROADMAP.md Phase U11): a world plane through
/// the origin, or a flat face or plane the user tapped -- since U12 remembered
/// by a `GeometryRef`, so the mirror follows it.
enum MirrorPlane: Hashable {
    case yz, xz, xy
    case picked(origin: Point3, normal: Vector3, reference: GeometryRef?)

    var plane: (origin: Point3, normal: Vector3) {
        switch self {
        case .yz: return (.zero, Vector3(x: 1, y: 0, z: 0))
        case .xz: return (.zero, Vector3(x: 0, y: 1, z: 0))
        case .xy: return (.zero, Vector3(x: 0, y: 0, z: 1))
        case .picked(let o, let n, _): return (o, n)
        }
    }

    var reference: GeometryRef? {
        if case .picked(_, _, let ref) = self { return ref }
        return nil
    }
}

/// The axis a circular Pattern turns about (ROADMAP.md U12): a world axis
/// through the origin, or a picked edge, round face or plane (its normal).
struct PatternAxisPick: Equatable {
    let reference: GeometryRef
    let origin: Point3
    let axis: Vector3
    let label: String
}

enum PatternKind: Equatable { case linear, circular }

/// The section view's true cut faces (ROADMAP.md U12) and their outlines,
/// for the renderer; `generation` tells it when to re-upload.
struct SectionCaps {
    let generation: Int
    let mesh: Mesh
    let outlines: EdgePolylines
}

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
        case .face(let base, let point, let normal?) where modifyBody != nil:
            // The reference names a face of the mirror's *input*; a face
            // tapped on the reflected half of the preview isn't one, and
            // resolving it there found some other face (HANDOFF 6.1.5). That
            // plane is kept as tapped, with nothing to follow.
            let reference = referenceNode(of: base).flatMap { node -> GeometryRef? in
                guard isOnShape(of: node, point: point, normal: normal) else { return nil }
                return .face(node: node, point: point, normal: normal)
            }
            mirrorPlane = .picked(origin: point, normal: normal, reference: reference)
        case .plane(let id):
            if let datum = doc.datums[id] { mirrorPlane = .picked(origin: datum.origin, normal: datum.normal, reference: .datum(id)) }
        default:
            if let body = item.body {
                selection.set([.body(body)])
                refreshMirrorSession()
            }
        }
    }

    /// The node a reference picked on body `base` names: the body as it is now.
    func headRef(of base: NodeID) -> NodeID? {
        bodies.first { $0.base == base }?.head
    }

    /// The node a face or edge picked on `base` names for this tool: the
    /// body's head -- unless that's this tool's own live step (Mirror and
    /// Pattern make theirs as soon as there's a body), whose shape is only
    /// the preview. Then it's the step's input: naming the step itself made
    /// it depend on itself, which crashed every evaluation (found by sweep).
    func referenceNode(of base: NodeID) -> NodeID? {
        // It called itself here (dee741c's sweep fix): Mirror or a circular
        // Pattern, then a tap on a flat face, overflowed the stack.
        guard let head = headRef(of: base) else { return nil }
        if head == mirrorSessionNode, case .mirror(let input, _, _, _, _)? = doc.nodes[head]?.operation { return input }
        if head == patternSessionNode, case .pattern(let input, _)? = doc.nodes[head]?.operation { return input }
        return head
    }

    /// Whether a flat face through `point`, facing `normal`, is on `node`'s
    /// evaluated shape (not just on a preview drawn from it).
    func isOnShape(of node: NodeID, point: Point3, normal: Vector3) -> Bool {
        guard let shape = evaluatedShapes[node], let plane = try? shape.planarFace(nearestTo: point, facing: normal),
              let box = try? shape.boundingBox() else { return false }
        let off = (point.x - plane.origin.x) * plane.normal.x + (point.y - plane.origin.y) * plane.normal.y
            + (point.z - plane.origin.z) * plane.normal.z
        let t = 1e-3
        return abs(off) < t && plane.normal.x * normal.x + plane.normal.y * normal.y + plane.normal.z * normal.z > 0.999
            && point.x >= box.min.x - t && point.x <= box.max.x + t && point.y >= box.min.y - t && point.y <= box.max.y + t
            && point.z >= box.min.z - t && point.z <= box.max.z + t
    }

    /// Mirror previews live (U13): its step is made as soon as there's a body,
    /// and re-made in place as the plane or Join both / Reflection only
    /// changes. Picking another body moves the step to it.
    func refreshMirrorSession() {
        guard activeTool == .mirror, let body = modifyBody else { return }
        let (origin, normal) = mirrorPlane.plane
        if let node = mirrorSessionNode, case .mirror(let input, _, _, _, _)? = doc.nodes[node]?.operation {
            if doc.body(containing: node)?.base == body.base {
                doc.replaceOperation(of: node, with: .mirror(node: input, origin: origin, normal: normal,
                                                             keepOriginal: mirrorKeepOriginal, reference: mirrorPlane.reference))
                reevaluate()
                return
            }
            doc.removeStep(node)
        }
        mirrorSessionNode = doc.appendStep(.mirror(node: body.head, origin: origin, normal: normal, keepOriginal: mirrorKeepOriginal,
                                                   reference: mirrorPlane.reference))
        reevaluate()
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
        case .circular:
            if let pick = patternAxisPick {
                return .circular(origin: pick.origin, axis: pick.axis, count: max(1, patternCount), angle: patternAngle,
                                 reference: pick.reference)
            }
            return .circular(origin: .zero, axis: v, count: max(1, patternCount), angle: patternAngle)
        }
    }

    /// A tap while Pattern is open: for a circular pattern, a straight or round
    /// edge, a round face or a plane becomes the axis (U12); anything else
    /// picks the body.
    func patternTap(_ item: SelectionItem) {
        if patternKind == .circular, modifyBody != nil, let pick = patternAxis(from: item) {
            patternAxisPick = pick
            refreshPatternSession()
            return
        }
        if let body = item.body, body != modifyBody?.base {
            // Another body: the pattern moves to it.
            if let node = patternSessionNode, doc.nodes[node] != nil { doc.removeStep(node) }
            patternSessionNode = nil
            selection.set([.body(body)])
            applyPattern()
        }
    }

    private func patternAxis(from item: SelectionItem) -> PatternAxisPick? {
        let reference: GeometryRef
        let label: String
        switch item {
        case .edge(let base, let point):
            guard let head = referenceNode(of: base) else { return nil }
            reference = .edge(node: head, point: point)
            label = "a picked edge"
        case .face(let base, let point, nil):
            guard let head = referenceNode(of: base) else { return nil }
            reference = .face(node: head, point: point, normal: nil)
            label = "a round face's axis"
        case .plane(let id):
            reference = .datum(id)
            label = "\(doc.planeName(id))'s normal"
        default:
            return nil
        }
        guard let axis = try? GeometryResolver.axis(of: reference, datums: doc.datums, shapeFor: { [evaluatedShapes] node in
            guard let shape = evaluatedShapes[node] else { throw EvaluationError.missingNode(node) }
            return shape
        }) else { return nil }
        return PatternAxisPick(reference: reference, origin: axis.origin, axis: axis.direction, label: label)
    }

    /// The circular pattern's picked axis, drawn while Pattern is open.
    var patternAxisLine: [SIMD3<Float>]? {
        guard activeTool == .pattern, patternKind == .circular, let pick = patternAxisPick else { return nil }
        let h = sceneBounds.map { b in max(b.max.x - b.min.x, b.max.y - b.min.y, b.max.z - b.min.z) } ?? 50
        let u = pick.axis.normalized, o = pick.origin
        return [f(Point3(x: o.x - u.x * h, y: o.y - u.y * h, z: o.z - u.z * h)),
                f(Point3(x: o.x + u.x * h, y: o.y + u.y * h, z: o.z + u.z * h))]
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
            guard !faces.isEmpty else { return }
            guard let base = faces.first?.body, let body = bodies.first(where: { $0.base == base }) else { return }
            let open = faces.filter { $0.body == base }.map { FacePoint(point: $0.point, normal: $0.normal) }
            shellSessionNode = doc.appendStep(.shell(node: body.head, openFaces: open, thickness: shellThickness))
        }
        reevaluate()
    }

    /// Shell previews live (U13): the first face tapped hollows the body, and
    /// each further face tapped opens too. A face of the hollowed preview only
    /// counts if it lies on an outer face of the body as it was -- the outer
    /// walls do (walls grow inward); the new inner walls don't, and tapping
    /// one is ignored rather than handed to OCCT as a face that isn't there.
    func refreshShellSession() {
        guard activeTool == .shell else { return }
        guard let node = shellSessionNode, case .shell(let input, var open, let t)? = doc.nodes[node]?.operation else {
            if !selection.faces.isEmpty { applyShell() }
            return
        }
        guard let inputShape = evaluatedShapes[input], let base = doc.body(containing: node)?.base else { return }
        var added = false
        for face in selection.faces where face.body == base {
            guard let normal = face.normal,
                  let plane = try? inputShape.planarFace(nearestTo: face.point, facing: normal) else { continue }
            let p = face.point, o = plane.origin, n = plane.normal
            let off = (p.x - o.x) * n.x + (p.y - o.y) * n.y + (p.z - o.z) * n.z
            // Already open: an open face on the same plane.
            let already = open.contains { q in
                guard let m = q.normal, m.x * n.x + m.y * n.y + m.z * n.z > 0.9999 else { return false }
                return abs((q.point.x - o.x) * n.x + (q.point.y - o.y) * n.y + (q.point.z - o.z) * n.z) < 1e-4
            }
            guard abs(off) < 1e-4, !already else { continue }
            open.append(FacePoint(point: face.point, normal: normal))
            added = true
        }
        guard added else { return }
        doc.replaceOperation(of: node, with: .shell(node: input, openFaces: open, thickness: t))
        reevaluate()
    }

    /// How many faces this Shell session leaves open.
    var shellOpenFaceCount: Int {
        guard let node = shellSessionNode, case .shell(_, let open, _)? = doc.nodes[node]?.operation else { return 0 }
        return open.count
    }

    /// Whether the body Shell acts on has a fillet or chamfer -- the one case
    /// its OCCT warning is about (U13: it used to show on every Shell).
    var shellBodyHasFillet: Bool {
        let base = shellSessionNode.flatMap { doc.body(containing: $0)?.base } ?? selection.faces.first?.body
        guard let base, let body = bodies.first(where: { $0.base == base }) else { return false }
        return body.steps.contains { id in
            switch doc.nodes[id]?.operation {
            case .fillet?, .chamfer?: return true
            default: return false
            }
        }
    }

    // MARK: - Offset Face (a curved face under Push/Pull since U13)

    /// The one selected face when it's curved (a flat one is a push/pull).
    var offsetFaceTarget: (base: NodeID, point: Point3, normal: Vector3?)? {
        guard selection.count == 1, case .face(let base, let point, nil) = selection.items[0] else { return nil }
        return (base, point, nil)
    }

    var offsetFaceDistance: Double {
        guard let node = offsetFaceNode, case .offsetFace(_, _, _, let d)? = doc.nodes[node]?.operation else { return 0 }
        return d
    }

    /// The glyph on the face, along its normal there (into a hole's middle
    /// for a hole: out of the material is "out").
    var offsetFaceHandle: DragHandleGeometry? {
        guard activeTool == .pushPull, let face = offsetFaceTarget,
              let body = bodies.first(where: { $0.base == face.base }) else { return nil }
        let input: NodeID
        if let node = offsetFaceNode, case .offsetFace(let i, _, _, _)? = doc.nodes[node]?.operation { input = i } else { input = body.head }
        // U13 fix: a curved face is remembered by its centroid, which for a
        // full cylinder's side lies on its axis, inside the part -- every
        // surface point is equally far from it, so it projects nowhere and
        // there was no normal, no arrow, and (typed values go through the
        // arrow) no way to offset at all. The arrow now stands on the face
        // as drawn: its mesh vertex nearest the camera, visible by construction.
        guard let anchor = curvedFaceAnchor(base: face.base, centroid: face.point),
              let shape = evaluatedShapes[input],
              let index = try? shape.faceIndex(nearestTo: face.point, normal: nil),
              let n = try? shape.faceNormal(at: index, near: Point3(x: Double(anchor.x), y: Double(anchor.y), z: Double(anchor.z)))
        else { return nil }
        return DragHandleGeometry(kind: .offsetFace, anchor: anchor, axis: simd_normalize(f(n)), symmetric: false,
                                  outline: [], value: offsetFaceDistance)
    }

    /// The point of a curved face, as drawn now, nearest the camera.
    private func curvedFaceAnchor(base: NodeID, centroid: Point3) -> SIMD3<Float>? {
        guard let body = bodies.first(where: { $0.base == base }),
              let range = bodyRanges.first(where: { $0.nodeID == body.head }), let mesh,
              let local = try? range.shape.faceIndex(nearestTo: centroid, normal: nil) else { return nil }
        let id = UInt32(range.faces.lowerBound + local)
        let vertices: [SIMD3<Float>]
        if let cached = faceOutlineCache, cached.meshRevision == meshRevision, cached.faceID == id {
            vertices = cached.outline
        } else {
            vertices = (0..<mesh.vertexCount).filter { mesh.faceIds[$0] == id }.map {
                SIMD3<Float>(mesh.vertices[$0 * 3], mesh.vertices[$0 * 3 + 1], mesh.vertices[$0 * 3 + 2])
            }
            faceOutlineCache = (meshRevision, id, vertices)
        }
        guard let eye = camera.snapshot?()?.eye else { return vertices.first }
        return vertices.min { simd_distance_squared($0, eye) < simd_distance_squared($1, eye) }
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

    // MARK: - Replace Face (ROADMAP.md U12)

    /// What Replace Face would do with the selection: the flat face that
    /// moves (the first face picked, or the second after Swap) and what it
    /// moves onto -- the other face, or a selected plane.
    var replaceFacePlan: (face: (base: NodeID, point: Point3, normal: Vector3), target: GeometryRef, targetName: String)? {
        let faces = selection.items.compactMap { item -> (base: NodeID, point: Point3, normal: Vector3?)? in
            if case .face(let base, let point, let normal) = item { return (base, point, normal) }
            return nil
        }
        let ordered = replaceFaceSwapped && faces.count == 2 ? faces.reversed() : faces
        guard let moving = ordered.first, let movingNormal = moving.normal else { return nil }
        if ordered.count == 2 {
            let t = ordered[1]
            guard let head = headRef(of: t.base) else { return nil }
            let name = (bodies.first { $0.base == t.base }?.name ?? "a body") + (t.normal == nil ? "'s curved face" : "'s face")
            return ((moving.base, moving.point, movingNormal), .face(node: head, point: t.point, normal: t.normal), name)
        }
        if faces.count == 1, let plane = selection.planes.first {
            return ((moving.base, moving.point, movingNormal), .datum(plane), doc.planeName(plane))
        }
        return nil
    }

    /// Why Replace Face can't run yet, for its panel.
    var replaceFaceHint: String {
        let faces = selection.faces.count
        if replaceFacePlan != nil { return "" }
        if faces == 0 { return "Tap the flat face to move, then the face or plane to move it onto." }
        if faces == 1 && selection.planes.isEmpty { return "Now tap the face or plane to move it onto." }
        return "The face that moves has to be flat -- try Swap."
    }

    func applyReplaceFace() {
        guard let plan = replaceFacePlan, let body = bodies.first(where: { $0.base == plan.face.base }) else { return }
        guard doc.appendStep(.replaceFace(node: body.head, point: plan.face.point, normal: plan.face.normal,
                                          target: plan.target)) != nil else { return }
        replaceFaceSwapped = false
        selection.set([.body(body.base)])
        endTool()
        reevaluate()
    }

    /// The tool sessions end when their tool does, or their selection moves on.
    func endModifySessionsIfNeeded() {
        if activeTool != .replaceFace { replaceFaceSwapped = false }
        if activeTool != .pattern { patternSessionNode = nil; patternAxisPick = nil }
        if activeTool != .shell { shellSessionNode = nil }
        if activeTool != .mirror { mirrorSessionNode = nil }
        if activeTool != .combine { combineSessionNodes = [] }
        if activeTool != .split { splitPickedPlane = nil }
        if activeTool != .hole { holeSessionNode = nil }
        if activeTool != .pushPull { offsetFaceNode = nil }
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

    // U12: sketches, planes and folders in folders.

    func move(sketch id: SketchID, toFolder folder: FolderID?) {
        doc.move(sketch: id, toFolder: folder)
        reevaluate()
    }

    func move(plane id: DatumID, toFolder folder: FolderID?) {
        doc.move(plane: id, toFolder: folder)
        reevaluate()
    }

    func move(folder id: FolderID, into parent: FolderID?) {
        guard doc.move(folder: id, into: parent) else { return }
        reevaluate()
    }

    func addFolder(in parent: FolderID?) {
        doc.addFolder(in: parent)
        reevaluate()
    }

    /// Folders `id` may move into: any that isn't itself or inside it.
    func folderDestinations(for id: FolderID) -> [FolderID] {
        doc.orderedFolders.filter { !doc.folderAncestry($0).contains(id) }
    }

    /// A folder's name with the folders it's inside, for menus ("Outer / Inner").
    func folderPath(_ id: FolderID) -> String {
        doc.folderAncestry(id).reversed().compactMap { doc.folders[$0]?.name }.joined(separator: " / ")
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

    /// Computes the section's cut faces for every drawn body -- off the main
    /// thread, on copies (meshing writes into a shape), the latest request
    /// winning: one that arrives mid-computation runs once it's done.
    func refreshSectionCaps() {
        guard let s = section, !displayedBodies.isEmpty else {
            sectionCaps = nil
            return
        }
        guard !sectionCapsInFlight else {
            sectionCapsPending = true
            return
        }
        sectionCapsInFlight = true
        sectionCapsGeneration &+= 1
        let generation = sectionCapsGeneration
        let shapes = displayedBodies.map(\.shape)
        let origin = s.origin, normal = s.normal, deflection = currentDeflection
        Task.detached(priority: .userInitiated) {
            let caps = shapes.compactMap { shape -> (mesh: Mesh, edges: EdgePolylines)? in
                guard let copy = try? shape.copied(),
                      let faces = try? copy.sectionFaces(origin: origin, normal: normal),
                      let mesh = try? faces.tessellated(deflection: deflection),
                      let edges = try? faces.edgePolylines(deflection: deflection) else { return nil }
                return (mesh, edges)
            }
            let merged = AppModel.merged(caps)
            await MainActor.run {
                self.sectionCapsInFlight = false
                if self.section != nil {
                    self.sectionCaps = merged.map { SectionCaps(generation: generation, mesh: $0.mesh, outlines: $0.edges) }
                        ?? SectionCaps(generation: generation, mesh: .empty, outlines: .empty)
                }
                if self.sectionCapsPending {
                    self.sectionCapsPending = false
                    self.refreshSectionCaps()
                }
            }
        }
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

// MARK: - Split (HANDOFF 6.6.5)

/// Where Split cuts: across an axis through the body's middle (moved along
/// it by an offset), or along a flat face tapped while it's open.
struct SplitPlane: Hashable {
    var origin: Point3
    var normal: Vector3
}

extension AppModel {
    /// The plane Split would cut along, for the body it acts on.
    var splitPlane: SplitPlane? {
        if let picked = splitPickedPlane { return picked }
        guard let body = modifyBody, let b = bounds(of: body) else { return nil }
        var normal = [0.0, 0.0, 0.0]
        normal[splitAxis] = 1
        var centre = [(b.min.x + b.max.x) / 2, (b.min.y + b.max.y) / 2, (b.min.z + b.max.z) / 2]
        centre[splitAxis] += splitOffset
        return SplitPlane(origin: Point3(x: centre[0], y: centre[1], z: centre[2]),
                          normal: Vector3(x: normal[0], y: normal[1], z: normal[2]))
    }

    /// The plane drawn while Split is open.
    var splitPlaneOutline: [SIMD3<Float>]? {
        guard activeTool == .split, let plane = splitPlane else { return nil }
        let datum = Datum(origin: plane.origin, normal: plane.normal)
        let h = modifyBody.flatMap { bounds(of: $0) }.map { b in
            max(b.max.x - b.min.x, b.max.y - b.min.y, b.max.z - b.min.z) * 0.75
        } ?? Self.planeDisplayHalfSize
        return [(-h, -h), (h, -h), (h, h), (-h, h), (-h, -h)].map { f(datum.worldPoint(from: Point2(x: $0.0, y: $0.1))) }
    }

    /// A tap while Split is open: a flat face is the plane to cut along;
    /// anything else picks its body.
    func splitTap(_ item: SelectionItem) {
        if case .face(let base, let point, let normal?) = item, base == modifyBody?.base {
            splitPickedPlane = SplitPlane(origin: point, normal: normal)
            return
        }
        if let body = item.body {
            selection.set([.body(body)])
            splitPickedPlane = nil
        }
    }

    /// ✓: the body in two -- it keeps the side the plane faces, a copy named
    /// "<name> (other half)" the rest. Both are selected.
    @discardableResult
    func applySplit() -> Bool {
        guard let body = modifyBody, let plane = splitPlane else { return false }
        // A plane that misses the body (an outside face) would leave one half
        // empty -- a failed step. Said instead, and nothing is split.
        if let b = bounds(of: body) {
            let sides = [b.min.x, b.max.x].flatMap { x in [b.min.y, b.max.y].flatMap { y in [b.min.z, b.max.z].map { z in
                (x - plane.origin.x) * plane.normal.x + (y - plane.origin.y) * plane.normal.y + (z - plane.origin.z) * plane.normal.z
            } } }
            guard sides.contains(where: { $0 > 1e-6 }), sides.contains(where: { $0 < -1e-6 }) else {
                notice = "That plane doesn't cut through the body -- pick one across it."
                return false
            }
        }
        guard let other = doc.splitBody(head: body.head, origin: plane.origin, normal: plane.normal,
                                        otherName: "\(body.name) (other half)") else { return false }
        let otherBase = doc.chain(endingAt: other).first ?? other
        selection.set([.body(body.base), .body(otherBase)])
        splitPickedPlane = nil
        splitOffset = 0
        reevaluate()
        return true
    }
}

// MARK: - Hole (HANDOFF 6.6.7)

extension AppModel {
    /// Where a tap's ray meets the plane of the flat face it picked.
    static func facePoint(of tap: CanvasTap, item: SelectionItem?) -> Point3? {
        guard case .face(_, let p, let n?)? = item, let ray = tap.ray else { return nil }
        let o = Point3(x: Double(ray.origin.x), y: Double(ray.origin.y), z: Double(ray.origin.z))
        let d = Vector3(x: Double(ray.direction.x), y: Double(ray.direction.y), z: Double(ray.direction.z))
        let denom = d.x * n.x + d.y * n.y + d.z * n.z
        guard abs(denom) > 1e-9 else { return nil }
        let t = ((p.x - o.x) * n.x + (p.y - o.y) * n.y + (p.z - o.z) * n.z) / denom
        return Point3(x: o.x + d.x * t, y: o.y + d.y * t, z: o.z + d.z * t)
    }

    /// The Hole tool opened on a selected flat face: the hole is made at
    /// once, where the face was tapped.
    func startHoleSession() {
        guard activeTool == .hole, holeSessionNode == nil, case .face(let base, let point, let normal?)? = selection.items.first,
              let body = bodies.first(where: { $0.base == base }) else { return }
        holeSessionNode = doc.appendStep(.hole(node: body.head, point: lastFaceTapPoint ?? point, normal: normal, spec: holeSpec))
        reevaluate()
    }

    /// A tap while Hole is open: on a flat face of the body, the hole moves there.
    func holeTap(_ item: SelectionItem) {
        guard case .face(let base, let point, let normal?) = item else { return }
        guard let node = holeSessionNode, case .hole(let input, _, _, let spec)? = doc.nodes[node]?.operation,
              doc.body(containing: node)?.base == base else {
            selection.set([item])
            holeSessionNode = nil
            startHoleSession()
            return
        }
        doc.replaceOperation(of: node, with: .hole(node: input, point: lastFaceTapPoint ?? point, normal: normal, spec: spec))
        reevaluate()
    }

    func refreshHoleSession() {
        guard activeTool == .hole, let node = holeSessionNode,
              case .hole(let input, let point, let normal, _)? = doc.nodes[node]?.operation else { return }
        doc.replaceOperation(of: node, with: .hole(node: input, point: point, normal: normal, spec: holeSpec))
        reevaluate()
    }

    /// A screw size picked: its clearance hole, with the head as it is.
    func pickHoleSize(_ size: String) {
        holeSize = size
        if let spec = HoleSpec.metric(size, head: holeSpec.head) {
            var s = spec
            s.depth = holeSpec.depth
            holeSpec = s
        }
    }

    func pickHoleHead(_ head: HoleSpec.Head) {
        if let spec = HoleSpec.metric(holeSize, head: head) {
            var s = spec
            s.depth = holeSpec.depth
            holeSpec = s
        } else {
            holeSpec.head = head
            if head != .plain, holeSpec.headDiameter <= holeSpec.diameter {
                holeSpec.headDiameter = holeSpec.diameter * 1.8
                holeSpec.headDepth = holeSpec.diameter
            }
        }
    }
}

