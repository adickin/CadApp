import Foundation

public struct NodeID: Hashable, Codable, Sendable {
    public let uuid: UUID
    public init() { self.uuid = UUID() }
    public init(uuid: UUID) { self.uuid = uuid }
}

public struct Vector3: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var z: Double
    public init(x: Double, y: Double, z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }

    public static let zero = Vector3(x: 0, y: 0, z: 0)

    public var magnitude: Double { (x * x + y * y + z * z).squareRoot() }

    public var normalized: Vector3 {
        let m = magnitude
        guard m > 0 else { return self }
        return Vector3(x: x / m, y: y / m, z: z / m)
    }

    public func cross(_ other: Vector3) -> Vector3 {
        Vector3(
            x: y * other.z - z * other.y,
            y: z * other.x - x * other.z,
            z: x * other.y - y * other.x
        )
    }

    public func dot(_ other: Vector3) -> Double {
        x * other.x + y * other.y + z * other.z
    }
}

/// A position, distinct from `Vector3` (a direction/size) -- cad-app-design.md
/// SS3.3 uses both (e.g. `box(origin: Point3, size: Vector3, ...)`).
public struct Point3: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var z: Double
    public init(x: Double, y: Double, z: Double) {
        self.x = x
        self.y = y
        self.z = z
    }

    public static let zero = Point3(x: 0, y: 0, z: 0)
}

/// cad-app-design.md SS3.1: only option in v1.
public enum Unit: String, Codable, Sendable {
    case millimeters
}

public struct Node: Codable, Equatable, Sendable {
    public let id: NodeID
    public var operation: Operation
    public var isSuppressed: Bool

    public init(id: NodeID = NodeID(), operation: Operation, isSuppressed: Bool = false) {
        self.id = id
        self.operation = operation
        self.isSuppressed = isSuppressed
    }

    /// The design doc (SS3.1) has this stored on `Node`. Kept computed here
    /// instead -- `operation` already carries every upstream `NodeID` it
    /// depends on (fillet's `JunctionRef`, boolean's `target`/`tool`, etc.),
    /// so a second stored copy would just be a second place for the two to
    /// drift out of sync.
    public var inputs: [NodeID] { operation.referencedNodeIDs }
}

/// The real multi-root DAG per cad-app-design.md SS3.1. Phase 1's
/// array-based, single-root `Document` is gone -- every node is now looked
/// up by `NodeID`, `roots` lists the nodes not consumed by another node, and
/// `datums`/`sketches` are the side tables SS3.1 specifies.
public struct Document: Codable, Equatable, Sendable {
    public var formatVersion: Int
    public var units: Unit
    public var nodes: [NodeID: Node]
    public var roots: [NodeID]
    public var datums: [DatumID: Datum]
    public var sketches: [SketchID: Sketch]
    /// ROADMAP.md Phase 6j. Absent in documents saved before it existed.
    public var measurements: [MeasurementID: ModelMeasurement]
    /// ROADMAP.md Phase U6 (see `Bodies.swift`): each body's name and
    /// visibility, keyed by its base node; every step in the order it was
    /// made; every sketch in the order it was made. Version-1 documents have
    /// none of these and are migrated on decode.
    public var bodyInfo: [NodeID: BodyInfo]
    public var stepOrder: [NodeID]
    public var sketchOrder: [SketchID]
    /// ROADMAP.md Phase U2: user construction planes (in `datums`), in the
    /// order made, and their names.
    public var planeOrder: [DatumID]
    public var planeNames: [DatumID: String]
    /// ROADMAP.md Phase U11: Outliner folders (see `Folders.swift`) -- each
    /// folder, their order, and which folder each body (by base) is in.
    public var folders: [FolderID: Folder] = [:]
    public var folderOrder: [FolderID] = []
    public var bodyFolder: [NodeID: FolderID] = [:]
    /// ROADMAP.md Phase U12: folders inside folders, and sketches and
    /// construction planes in folders. Absent in U11 files.
    public var folderParent: [FolderID: FolderID] = [:]
    public var sketchFolder: [SketchID: FolderID] = [:]
    public var planeFolder: [DatumID: FolderID] = [:]
    /// ROADMAP.md Phase U11: named camera positions with their section state.
    public var savedViews: [SavedView] = []

    public init(
        formatVersion: Int = Document.currentFormatVersion,
        units: Unit = .millimeters,
        nodes: [NodeID: Node] = [:],
        roots: [NodeID] = [],
        datums: [DatumID: Datum] = BuiltInDatum.all,
        sketches: [SketchID: Sketch] = [:],
        measurements: [MeasurementID: ModelMeasurement] = [:],
        bodyInfo: [NodeID: BodyInfo] = [:],
        stepOrder: [NodeID] = [],
        sketchOrder: [SketchID] = [],
        planeOrder: [DatumID] = [],
        planeNames: [DatumID: String] = [:]
    ) {
        self.formatVersion = formatVersion
        self.units = units
        self.nodes = nodes
        self.roots = roots
        self.datums = datums
        self.sketches = sketches
        self.measurements = measurements
        self.bodyInfo = bodyInfo
        self.stepOrder = stepOrder
        self.sketchOrder = sketchOrder
        self.planeOrder = planeOrder
        self.planeNames = planeNames
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        formatVersion = try c.decode(Int.self, forKey: .formatVersion)
        units = try c.decode(Unit.self, forKey: .units)
        nodes = try c.decode([NodeID: Node].self, forKey: .nodes)
        roots = try c.decode([NodeID].self, forKey: .roots)
        datums = try c.decode([DatumID: Datum].self, forKey: .datums)
        sketches = try c.decode([SketchID: Sketch].self, forKey: .sketches)
        measurements = try c.decodeIfPresent([MeasurementID: ModelMeasurement].self, forKey: .measurements) ?? [:]
        bodyInfo = try c.decodeIfPresent([NodeID: BodyInfo].self, forKey: .bodyInfo) ?? [:]
        stepOrder = try c.decodeIfPresent([NodeID].self, forKey: .stepOrder) ?? []
        sketchOrder = try c.decodeIfPresent([SketchID].self, forKey: .sketchOrder) ?? []
        planeOrder = try c.decodeIfPresent([DatumID].self, forKey: .planeOrder) ?? []
        planeNames = try c.decodeIfPresent([DatumID: String].self, forKey: .planeNames) ?? [:]
        folders = try c.decodeIfPresent([FolderID: Folder].self, forKey: .folders) ?? [:]
        folderOrder = try c.decodeIfPresent([FolderID].self, forKey: .folderOrder) ?? []
        bodyFolder = try c.decodeIfPresent([NodeID: FolderID].self, forKey: .bodyFolder) ?? [:]
        folderParent = try c.decodeIfPresent([FolderID: FolderID].self, forKey: .folderParent) ?? [:]
        sketchFolder = try c.decodeIfPresent([SketchID: FolderID].self, forKey: .sketchFolder) ?? [:]
        planeFolder = try c.decodeIfPresent([DatumID: FolderID].self, forKey: .planeFolder) ?? [:]
        savedViews = try c.decodeIfPresent([SavedView].self, forKey: .savedViews) ?? []
        if formatVersion < 2 { migrateFromSingleTip() }
    }

    public func node(_ id: NodeID) -> Node? {
        nodes[id]
    }

    /// Every upstream node `node`'s evaluation depends on -- `Node.inputs`
    /// (the operation's own references) *plus* dependencies that live
    /// outside the operation.
    ///
    /// There's exactly one of those, and it arrived with ROADMAP.md Phase
    /// 6b: an extrude/revolve whose sketch is seated on another body's face
    /// (`SketchPlaneRef.face`) depends on that body, even though its
    /// `Operation` mentions only a `SketchID`. The sketch lives in the
    /// `sketches` side table, so only the `Document` can see the link --
    /// which is why this is a method here rather than another case in
    /// `Operation.referencedNodeIDs`.
    ///
    /// `Evaluator` hashes against this, not `Node.inputs`, so editing the
    /// base body correctly re-evaluates everything sketched on its faces
    /// instead of serving a stale cached shape.
    public func dependencies(of node: Node) -> [NodeID] {
        var result = node.operation.referencedNodeIDs
        func add(_ id: NodeID) { if !result.contains(id) { result.append(id) } }
        if let sketchID = node.operation.referencedSketchID, let sketch = sketches[sketchID] {
            if let planeNode = sketch.plane.referencedNodeID { add(planeNode) }
            // ROADMAP.md Phase U12: live projected geometry follows its body.
            for link in sketch.projections { add(link.source) }
        }
        // ROADMAP.md Phase U12: geometry an operation refers to (`GeometryRef`).
        for id in node.operation.referenceNodeIDs { add(id) }
        return result
    }

    /// Whether `node`'s evaluation builds, anywhere upstream, on sketch
    /// `sketch` -- projecting that node into that sketch live would be a
    /// cycle (ROADMAP.md U12).
    public func node(_ node: NodeID, dependsOnSketch sketch: SketchID) -> Bool {
        var stack = [node]
        var seen: Set<NodeID> = []
        while let id = stack.popLast() {
            guard seen.insert(id).inserted, let n = nodes[id] else { continue }
            if n.operation.referencedSketchID == sketch { return true }
            stack += dependencies(of: n)
        }
        return false
    }

    /// Adds `node` to the document. `addAsRoot` controls whether it's also
    /// appended to `roots` -- pass false when the caller is about to
    /// reference it from another node's operation (e.g. as a fillet's
    /// input), since a node consumed by another node isn't a root.
    public mutating func add(_ node: Node, addAsRoot: Bool = true) {
        nodes[node.id] = node
        if !stepOrder.contains(node.id) { stepOrder.append(node.id) }
        if addAsRoot {
            roots.append(node.id)
        }
    }
}
