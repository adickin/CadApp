import Foundation

/// ROADMAP.md Phase U6: the document as N first-class bodies.
///
/// Before U6 a document had exactly one displayed root, "the tip", and every
/// other freestanding body was "staged" -- an unrooted node the App layer
/// rediscovered on every load by elimination. The tip was privileged (only it
/// could be filleted, joined onto, exported) and a body merged by a boolean
/// stopped being movable. The UI design doc has no such concept: there are
/// bodies, and you combine two of them explicitly.
///
/// Now every live body is a root, in `Document.roots`, in a stable display
/// order. A body's *identity* is the first node of its primary chain (its
/// "base", see `FeatureTimeline.primaryInput`): appending a fillet or a move
/// gives the body a new head node, but its base never changes, so names and
/// visibility (`bodyInfo`) are keyed by it. A boolean's tool body stops being
/// a root -- it now lives inside the target body's chain -- exactly as before.
public struct BodyInfo: Codable, Equatable, Sendable {
    public var name: String
    public var isHidden: Bool

    public init(name: String, isHidden: Bool = false) {
        self.name = name
        self.isHidden = isHidden
    }
}

/// One live body, derived from the document (never stored).
public struct BodySummary: Identifiable, Equatable, Sendable {
    /// The body's current state: the root node every new step builds on.
    public let head: NodeID
    /// The first node of the body's primary chain -- its stable identity.
    public let base: NodeID
    public let name: String
    public let isHidden: Bool
    /// The primary chain, base first, head last.
    public let steps: [NodeID]
    public var id: NodeID { base }
}

extension Document {
    /// Bumped from 1 to 2 by Phase U6. Version-1 documents (one tip + staged
    /// bodies) are migrated on decode, see `migrateFromSingleTip()`.
    public static let currentFormatVersion = 2

    // MARK: - Reading

    /// Every live body, in display order.
    public var bodies: [BodySummary] {
        roots.compactMap { head in
            guard nodes[head] != nil else { return nil }
            let steps = chain(endingAt: head)
            let base = steps.first ?? head
            let info = bodyInfo[base]
            return BodySummary(
                head: head, base: base, name: info?.name ?? "Body", isHidden: info?.isHidden ?? false, steps: steps)
        }
    }

    /// Bodies shown: not hidden themselves, nor by their folder (U11).
    public var visibleBodies: [BodySummary] { bodies.filter { !$0.isHidden && !isHiddenByFolder($0) } }

    /// The primary chain leading to `head`, oldest first -- the generalised
    /// `FeatureTimeline.linearize`, which only ever walked `roots.first`.
    public func chain(endingAt head: NodeID) -> [NodeID] {
        var order: [NodeID] = []
        var current: NodeID? = head
        var seen: Set<NodeID> = []
        while let id = current, let node = nodes[id], seen.insert(id).inserted {
            order.append(id)
            current = FeatureTimeline.primaryInput(of: node.operation)
        }
        return order.reversed()
    }

    /// The live body `node` currently belongs to -- following it forward
    /// through every step that continues it, including a boolean that swallowed
    /// it as its tool (`MeasurementResolver.head`). `nil` if that leads nowhere
    /// live (the node was deleted, or is orphaned).
    public func body(containing node: NodeID) -> BodySummary? {
        let head = MeasurementResolver.head(of: node, in: self)
        return bodies.first { $0.head == head }
    }

    /// The body that was created or changed most recently, by `stepOrder` --
    /// what an action that needs "a" body (a join from a datum-plane sketch)
    /// acts on when the user hasn't picked one.
    public var mostRecentBody: BodySummary? {
        let live = bodies
        for id in stepOrder.reversed() {
            if let body = live.first(where: { $0.steps.contains(id) }) { return body }
        }
        return live.last
    }

    /// Every step that exists, in the order it was made (Phase U7's History).
    public var historySteps: [NodeID] {
        let ordered = stepOrder.filter { nodes[$0] != nil }
        let listed = Set(ordered)
        let missing = nodes.keys.filter { !listed.contains($0) }.sorted { $0.uuid.isOrdered(before: $1.uuid) }
        return ordered + missing
    }

    /// Sketches not used by any extrude/revolve -- "profiles" -- in the order
    /// they were made.
    public var unusedSketches: [SketchID] {
        let used = Set(nodes.values.compactMap { $0.operation.referencedSketchID })
        return orderedSketchIDs.filter { !used.contains($0) }
    }

    public var orderedSketchIDs: [SketchID] {
        let ordered = sketchOrder.filter { sketches[$0] != nil }
        let listed = Set(ordered)
        let missing = sketches.keys.filter { !listed.contains($0) }.sorted { $0.uuid.isOrdered(before: $1.uuid) }
        return ordered + missing
    }

    /// Every step a body's current shape depends on (ROADMAP.md Phase U7's
    /// History relevance filter): its own chain, the chains of bodies it
    /// absorbed by a boolean, and bodies its sketches sit on -- everything
    /// `dependencies(of:)` reaches from its head.
    public func steps(relevantTo head: NodeID) -> Set<NodeID> {
        var reached: Set<NodeID> = []
        var stack = [head]
        while let id = stack.popLast() {
            guard reached.insert(id).inserted, let node = nodes[id] else { continue }
            stack += dependencies(of: node)
        }
        return reached
    }

    /// Nodes whose operation names `node` as an input.
    public func successors(of node: NodeID) -> [NodeID] {
        nodes.values.filter { $0.operation.referencedNodeIDs.contains(node) }.map(\.id)
    }

    // MARK: - Editing

    /// A new freestanding body. Returns its node (head and base).
    @discardableResult
    public mutating func addBody(_ operation: Operation, name: String? = nil) -> NodeID {
        let node = Node(operation: operation)
        nodes[node.id] = node
        roots.append(node.id)
        stepOrder.append(node.id)
        bodyInfo[node.id] = BodyInfo(name: name ?? nextBodyName())
        return node.id
    }

    /// Adds a step that continues a live body: `operation`'s primary input
    /// (`FeatureTimeline.primaryInput`) must be a root, and the new node takes
    /// its place. A boolean also takes its tool out of `roots`, since the tool
    /// is now part of the target's chain. Returns nil (and changes nothing) if
    /// the primary input isn't a live body.
    @discardableResult
    public mutating func appendStep(_ operation: Operation) -> NodeID? {
        guard let input = FeatureTimeline.primaryInput(of: operation),
              let index = roots.firstIndex(of: input) else { return nil }
        if case .boolean(_, _, let tool) = operation {
            guard tool != input, roots.contains(tool) else { return nil }
        }
        let node = Node(operation: operation)
        nodes[node.id] = node
        roots[index] = node.id
        if case .boolean(_, _, let tool) = operation {
            roots.removeAll { $0 == tool }
        }
        stepOrder.append(node.id)
        return node.id
    }

    /// Combines two live bodies (given by their heads) into the target.
    @discardableResult
    public mutating func combine(_ op: BooleanOp, target: NodeID, tool: NodeID) -> NodeID? {
        appendStep(.boolean(op: op, target: target, tool: tool))
    }

    /// Changes one step's parameters in place. Its references must still name
    /// the same inputs -- this is for distances, radii and the like.
    public mutating func replaceOperation(of node: NodeID, with operation: Operation) {
        guard var existing = nodes[node] else { return }
        existing.operation = operation
        nodes[node] = existing
    }

    public mutating func setName(_ name: String, ofBody base: NodeID) {
        bodyInfo[base, default: BodyInfo(name: name)].name = name
    }

    public mutating func setHidden(_ hidden: Bool, ofBody base: NodeID) {
        let fallback = BodyInfo(name: nextBodyName())
        bodyInfo[base, default: fallback].isHidden = hidden
    }

    /// Removes a whole body and everything only it used.
    public mutating func deleteBody(head: NodeID) {
        guard roots.contains(head) else { return }
        roots.removeAll { $0 == head }
        collectGarbage()
    }

    /// Takes one step out of the history (ROADMAP.md Phase U7), keeping
    /// everything else:
    ///
    /// - a step that modifies one input (fillet, chamfer, move) is spliced
    ///   out -- whatever built on it builds on its input instead;
    /// - a boolean is spliced out the same way onto its target, and its tool
    ///   comes back as a body of its own;
    /// - a body's first step (a primitive, extrude or revolve) has nothing to
    ///   splice onto, so the whole chain it starts goes -- and if that chain
    ///   was some boolean's tool, the boolean goes too.
    ///
    /// Sketches seated on a removed node's faces, and measurements on it,
    /// are re-pointed at whatever replaced it.
    public mutating func removeStep(_ node: NodeID) {
        guard let operation = nodes[node]?.operation else { return }
        switch operation {
        case .fillet, .chamfer, .transform, .pushPull, .mirror, .pattern, .shell, .offsetFace, .replaceFace, .split, .hole:
            guard let input = FeatureTimeline.primaryInput(of: operation) else { return }
            splice(node, onto: input)
        case .boolean(_, let target, let tool):
            let rootIndex = roots.firstIndex(of: node)
            splice(node, onto: target)
            if !roots.contains(tool) {
                let at = rootIndex.map { min($0 + 1, roots.count) } ?? roots.count
                roots.insert(tool, at: at)
            }
        case .box, .cylinder, .extrude, .revolve:
            // Everything in this body's chain from here on, up to its head.
            var doomed: Set<NodeID> = [node]
            var current = node
            while let next = nodes.values.first(where: { FeatureTimeline.primaryInput(of: $0.operation) == current })?.id {
                doomed.insert(next)
                current = next
            }
            // A chain that was a boolean's tool takes the boolean with it.
            for boolean in nodes.values {
                if case .boolean(_, let target, let tool) = boolean.operation, doomed.contains(tool), !doomed.contains(boolean.id) {
                    splice(boolean.id, onto: target)
                }
            }
            // Bodies this chain had absorbed come back as bodies of their own.
            let rootIndex = roots.firstIndex { doomed.contains($0) } ?? roots.count
            let freed = doomed.compactMap { id -> NodeID? in
                guard case .boolean(_, _, let tool)? = nodes[id]?.operation, !doomed.contains(tool) else { return nil }
                return tool
            }.sorted { $0.uuid.isOrdered(before: $1.uuid) }
            roots.removeAll { doomed.contains($0) }
            roots.insert(contentsOf: freed.filter { !roots.contains($0) }, at: min(rootIndex, roots.count))
            for id in doomed { nodes[id] = nil }
        }
        collectGarbage()
    }

    /// Replaces every use of `node` with `replacement` and drops `node`.
    private mutating func splice(_ node: NodeID, onto replacement: NodeID) {
        for (id, existing) in nodes where id != node
            && (existing.operation.referencedNodeIDs.contains(node) || existing.operation.referenceNodeIDs.contains(node)) {
            nodes[id]?.operation = existing.operation.replacingReferences(to: node, with: replacement)
        }
        for (id, sketch) in sketches {
            if case .face(var face) = sketch.plane, face.node == node {
                face.node = replacement
                sketches[id]?.plane = .face(face)
            }
            for (i, link) in sketch.projections.enumerated() where link.source == node {
                sketches[id]?.projections[i].source = replacement
            }
        }
        for (id, measurement) in measurements {
            var m = measurement
            if m.a.node == node { m.a.node = replacement }
            if m.b.node == node { m.b.node = replacement }
            measurements[id] = m
        }
        if let index = roots.firstIndex(of: node) { roots[index] = replacement }
        roots = roots.uniqued()
        nodes[node] = nil
    }

    /// Drops every node no live body needs, and the side-table entries that
    /// pointed at them. "Needs" follows `dependencies(of:)`, so a body another
    /// body's sketch sits on survives.
    public mutating func collectGarbage() {
        var reachable: Set<NodeID> = []
        var stack = roots
        while let id = stack.popLast() {
            guard reachable.insert(id).inserted, let node = nodes[id] else { continue }
            stack += dependencies(of: node)
        }
        nodes = nodes.filter { reachable.contains($0.key) }
        roots = roots.filter { nodes[$0] != nil }
        stepOrder = stepOrder.filter { nodes[$0] != nil }
        let bases = Set(roots.map { chain(endingAt: $0).first ?? $0 })
        let allChainNodes = Set(nodes.keys)
        bodyInfo = bodyInfo.filter { bases.contains($0.key) || allChainNodes.contains($0.key) }
        // A profile on a face that no longer exists can never be opened again.
        sketches = sketches.filter { _, sketch in
            guard let node = sketch.plane.referencedNodeID else { return true }
            return nodes[node] != nil
        }
        sketchOrder = sketchOrder.filter { sketches[$0] != nil }
        measurements = measurements.filter { nodes[$0.value.a.node] != nil && nodes[$0.value.b.node] != nil }
        pruneFolders()
    }

    /// Records `sketch` under `id`, keeping creation order.
    public mutating func setSketch(_ sketch: Sketch, id: SketchID) {
        if sketches[id] == nil, !sketchOrder.contains(id) { sketchOrder.append(id) }
        sketches[id] = sketch
    }

    public mutating func removeSketch(_ id: SketchID) {
        sketches[id] = nil
        sketchOrder.removeAll { $0 == id }
    }

    /// "Body N", one past the highest N in use.
    public func nextBodyName() -> String {
        let numbers = bodyInfo.values.compactMap { info -> Int? in
            guard info.name.hasPrefix("Body ") else { return nil }
            return Int(info.name.dropFirst(5))
        }
        return "Body \((numbers.max() ?? 0) + 1)"
    }

    // MARK: - Migration

    /// Version 1 rooted the document at its tip alone and left every other
    /// freestanding body unrooted (the App layer called them "staged"). Every
    /// unreferenced node becomes a root -- the tip first, then the staged
    /// bodies in the order the App used to list them (by node ID) -- and the
    /// step order is reconstructed from the dependency graph.
    mutating func migrateFromSingleTip() {
        let referenced = Set(nodes.values.flatMap { $0.operation.referencedNodeIDs })
        let tip = roots.first.flatMap { nodes[$0] != nil && !referenced.contains($0) ? $0 : nil }
        let staged = nodes.keys
            .filter { !referenced.contains($0) && $0 != tip }
            .sorted { $0.uuid.isOrdered(before: $1.uuid) }
        roots = (tip.map { [$0] } ?? []) + staged

        var order: [NodeID] = []
        var visited: Set<NodeID> = []
        func visit(_ id: NodeID) {
            guard visited.insert(id).inserted, let node = nodes[id] else { return }
            for dependency in dependencies(of: node) { visit(dependency) }
            order.append(id)
        }
        for root in roots { visit(root) }
        for id in nodes.keys.sorted(by: { $0.uuid.isOrdered(before: $1.uuid) }) { visit(id) }
        stepOrder = order

        sketchOrder = sketches.keys.sorted { $0.uuid.isOrdered(before: $1.uuid) }
        bodyInfo = [:]
        for (i, root) in roots.enumerated() {
            bodyInfo[chain(endingAt: root).first ?? root] = BodyInfo(name: "Body \(i + 1)")
        }
        formatVersion = Document.currentFormatVersion
    }
}

extension Operation {
    /// The same operation with every input reference to `old` naming `new`.
    public func replacingReferences(to old: NodeID, with new: NodeID) -> Operation {
        func r(_ id: NodeID) -> NodeID { id == old ? new : id }
        func junction(_ j: JunctionRef) -> JunctionRef {
            switch j {
            case .between(let a, let b): return .between(r(a), r(b))
            case .selection(let node, let filter): return .selection(node: r(node), filter: filter)
            }
        }
        let mapped = mappingGeometryRefs { $0.replacingNode(old, with: new) }
        switch mapped {
        case .box, .cylinder, .extrude, .revolve:
            return mapped
        case .boolean(let op, let target, let tool):
            return .boolean(op: op, target: r(target), tool: r(tool))
        case .fillet(let j, let radius):
            return .fillet(junction: junction(j), radius: radius)
        case .chamfer(let j, let distance, let angle):
            return .chamfer(junction: junction(j), distance: distance, angle: angle)
        case .transform(let node, let matrix):
            return .transform(node: r(node), matrix: matrix)
        case .pushPull(let node, let point, let normal, let distance):
            return .pushPull(node: r(node), point: point, normal: normal, distance: distance)
        case .mirror(let node, let origin, let normal, let keep, let ref):
            return .mirror(node: r(node), origin: origin, normal: normal, keepOriginal: keep, reference: ref)
        case .pattern(let node, let spec):
            return .pattern(node: r(node), pattern: spec)
        case .shell(let node, let faces, let t):
            return .shell(node: r(node), openFaces: faces, thickness: t)
        case .offsetFace(let node, let point, let normal, let d):
            return .offsetFace(node: r(node), point: point, normal: normal, distance: d)
        case .replaceFace(let node, let point, let normal, let target):
            return .replaceFace(node: r(node), point: point, normal: normal, target: target)
        case .split(let node, let origin, let normal):
            return .split(node: r(node), origin: origin, normal: normal)
        case .hole(let node, let point, let normal, let spec):
            return .hole(node: r(node), point: point, normal: normal, spec: spec)
        }
    }
}

private extension Array where Element: Hashable {
    func uniqued() -> [Element] {
        var seen: Set<Element> = []
        return filter { seen.insert($0).inserted }
    }
}

extension Document {
    /// Split (HANDOFF 6.6.5): the body becomes the part on the side `normal`
    /// points to, and a copy of it -- a body of its own -- the other side.
    /// Returns the copy's head, or nil if `head` isn't a body.
    @discardableResult
    public mutating func splitBody(head: NodeID, origin: Point3, normal: Vector3, otherName: String? = nil) -> NodeID? {
        guard let copy = duplicateBody(head: head, name: otherName) else { return nil }
        guard appendStep(.split(node: head, origin: origin, normal: normal)) != nil else { return nil }
        return appendStep(.split(node: copy, origin: origin, normal: Vector3(x: -normal.x, y: -normal.y, z: -normal.z)))
    }
}

