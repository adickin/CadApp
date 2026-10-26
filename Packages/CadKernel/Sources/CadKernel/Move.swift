import Foundation

/// ROADMAP.md Phase U8: Move and Copy as document edits.
///
/// A body's Move is its trailing rigid `.transform` step -- translation and,
/// since U8, rotation, as one matrix. Moving a body again updates that step in
/// place rather than stacking another, so a body that has been dragged about
/// carries one Move, not dozens. Copy mode duplicates the body first and moves
/// the duplicate.
extension Document {
    /// The body's trailing Move, identity if its last step isn't one.
    public func trailingMove(of head: NodeID) -> Matrix4 {
        if case .transform(_, let matrix)? = nodes[head]?.operation, matrix.isRigid { return matrix }
        return .identity
    }

    /// Sets the body's Move to `matrix`: its trailing Move updated in place, or
    /// a new one appended. Returns the body's head afterwards; nil if `head`
    /// isn't a live body or `matrix` isn't rigid.
    ///
    /// What was recorded in the moved node's own coordinates -- measurements,
    /// and sketches drawn on its faces -- moves with it.
    @discardableResult
    public mutating func setMove(_ matrix: Matrix4, onBody head: NodeID) -> NodeID? {
        guard roots.contains(head), matrix.isRigid else { return nil }
        if case .transform(_, let old)? = nodes[head]?.operation, old.isRigid {
            replaceMove(of: head, with: matrix)
            return head
        }
        if matrix.isClose(to: .identity) { return head }
        return appendStep(.transform(node: head, matrix: matrix))
    }

    /// Changes the Move step `node` (anywhere in history -- the Move tool's
    /// trailing one, or one opened in History) to `matrix`, carrying what was
    /// recorded in its moved coordinates along: measurements, sketches on its
    /// faces, and geometry other steps refer to on it (ROADMAP.md U12 -- the
    /// History route used to skip this). False if `node` isn't a rigid Move.
    @discardableResult
    public mutating func replaceMove(of node: NodeID, with matrix: Matrix4) -> Bool {
        guard case .transform(let input, let old)? = nodes[node]?.operation, old.isRigid, matrix.isRigid else { return false }
        rebaseMeasurements(onNode: node, from: old, to: matrix)
        rebaseFaceSketches(onNode: node, from: old, to: matrix)
        rebaseGeometryRefs(onNode: node, from: old, to: matrix)
        replaceOperation(of: node, with: .transform(node: input, matrix: matrix))
        return true
    }

    private mutating func rebaseGeometryRefs(onNode node: NodeID, from old: Matrix4, to new: Matrix4) {
        guard let inverse = old.rigidInverse, !old.isClose(to: new) else { return }
        let delta = new * inverse
        for (id, n) in nodes where n.operation.referenceNodeIDs.contains(node) {
            nodes[id]?.operation = n.operation.mappingGeometryRefs { $0.rebased(onNode: node, by: delta) }
        }
    }

    private mutating func rebaseFaceSketches(onNode node: NodeID, from old: Matrix4, to new: Matrix4) {
        guard let inverse = old.rigidInverse, !old.isClose(to: new) else { return }
        let delta = new * inverse
        for (id, sketch) in sketches {
            guard case .face(var face) = sketch.plane, face.node == node else { continue }
            face.point = delta.apply(face.point)
            face.normal = delta.applyDirection(face.normal)
            sketches[id]?.plane = .face(face)
        }
    }

    /// A copy of a whole body as a new body of its own (Phase U8 Copy mode):
    /// every node of its tree -- its chain and the bodies it absorbed -- with
    /// fresh ids, and every sketch those nodes build from. A sketch on a face
    /// of the copied body is re-seated on the copy; one on another body's face
    /// keeps sitting there. Returns the copy's head.
    @discardableResult
    public mutating func duplicateBody(head: NodeID, name: String? = nil) -> NodeID? {
        guard roots.contains(head) else { return nil }
        var tree: Set<NodeID> = []
        var stack = [head]
        while let id = stack.popLast() {
            guard tree.insert(id).inserted, let node = nodes[id] else { continue }
            stack += node.operation.referencedNodeIDs
        }

        var nodeMap: [NodeID: NodeID] = [:]
        for id in tree { nodeMap[id] = NodeID() }
        var sketchMap: [SketchID: SketchID] = [:]
        for id in tree {
            if let sketch = nodes[id]?.operation.referencedSketchID, sketches[sketch] != nil, sketchMap[sketch] == nil {
                sketchMap[sketch] = SketchID()
            }
        }

        for old in orderedSketchIDs where sketchMap[old] != nil {
            guard var sketch = sketches[old] else { continue }
            if case .face(var face) = sketch.plane, let copied = nodeMap[face.node] {
                face.node = copied
                sketch.plane = .face(face)
            }
            for i in sketch.projections.indices {
                if let copied = nodeMap[sketch.projections[i].source] { sketch.projections[i].source = copied }
            }
            setSketch(sketch, id: sketchMap[old]!)
        }
        let ordered = historySteps.filter { tree.contains($0) }
        for old in ordered {
            guard let node = nodes[old], let id = nodeMap[old] else { continue }
            var operation = node.operation
            for (from, to) in nodeMap { operation = operation.replacingReferences(to: from, with: to) }
            operation = operation.replacingSketch(using: sketchMap)
            nodes[id] = Node(id: id, operation: operation, isSuppressed: node.isSuppressed)
            stepOrder.append(id)
        }

        guard let newHead = nodeMap[head] else { return nil }
        roots.append(newHead)
        let base = chain(endingAt: newHead).first ?? newHead
        bodyInfo[base] = BodyInfo(name: name ?? nextBodyName())
        // The copy goes in the original's folder (U11).
        let originalBase = chain(endingAt: head).first ?? head
        if let folder = bodyFolder[originalBase] { bodyFolder[base] = folder }
        return newHead
    }
}

extension Operation {
    /// The same operation building from the sketch `map` gives for its own.
    func replacingSketch(using map: [SketchID: SketchID]) -> Operation {
        switch self {
        case .extrude(let sketch, let region, let distance, let direction):
            return .extrude(sketch: map[sketch] ?? sketch, region: region, distance: distance, direction: direction)
        case .revolve(let sketch, let region, let axis, let angle):
            return .revolve(sketch: map[sketch] ?? sketch, region: region, axis: axis, angle: angle)
        default:
            return self
        }
    }
}
