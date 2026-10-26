import Foundation

public struct FolderID: Hashable, Codable, Sendable {
    public let uuid: UUID
    public init() { self.uuid = UUID() }
    public init(uuid: UUID) { self.uuid = uuid }
}

/// ROADMAP.md Phase U11 (UI design doc SS9: "Folders group items"): an
/// informal sub-assembly in the Outliner -- a named group of bodies that can
/// be shown and hidden together. Only display organisation: booleans, moves
/// and the rest never look at it.
public struct Folder: Codable, Hashable, Sendable {
    public var name: String
    public var isHidden: Bool

    public init(name: String, isHidden: Bool = false) {
        self.name = name
        self.isHidden = isHidden
    }
}

/// ROADMAP.md Phase U11 (UI design doc SS8: "Saved Views: named camera
/// positions that also store display and section state").
public struct SavedView: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public var name: String
    public var target: Point3
    public var azimuth: Double
    public var elevation: Double
    public var distance: Double
    public var orthographic: Bool
    public var section: SectionPlane?

    public init(id: UUID = UUID(), name: String, target: Point3, azimuth: Double, elevation: Double,
                distance: Double, orthographic: Bool, section: SectionPlane?) {
        self.id = id
        self.name = name
        self.target = target
        self.azimuth = azimuth
        self.elevation = elevation
        self.distance = distance
        self.orthographic = orthographic
        self.section = section
    }
}

/// A section view's cut (UI design doc SS8): everything on the far side of
/// the plane square to world axis `axis` (0/1/2) at `offset` is cut away --
/// the near side when `flipped`.
public struct SectionPlane: Codable, Hashable, Sendable {
    public var axis: Int
    public var offset: Double
    public var flipped: Bool
    /// ROADMAP.md Phase U12 (UI design doc SS8: "a 'Section Only' mode"):
    /// show only the cut faces, not the bodies. Absent in U11 files.
    public var sectionOnly: Bool

    public init(axis: Int, offset: Double, flipped: Bool = false, sectionOnly: Bool = false) {
        self.axis = axis
        self.offset = offset
        self.flipped = flipped
        self.sectionOnly = sectionOnly
    }

    private enum CodingKeys: String, CodingKey { case axis, offset, flipped, sectionOnly }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        axis = try c.decode(Int.self, forKey: .axis)
        offset = try c.decode(Double.self, forKey: .offset)
        flipped = try c.decode(Bool.self, forKey: .flipped)
        sectionOnly = try c.decodeIfPresent(Bool.self, forKey: .sectionOnly) ?? false
    }

    /// A point on the cut plane.
    public var origin: Point3 {
        var p = [0.0, 0.0, 0.0]
        p[axis] = offset
        return Point3(x: p[0], y: p[1], z: p[2])
    }

    /// The kept side as a plane: points `p` with normal . p <= d are kept.
    public var normal: Vector3 {
        var v = [0.0, 0.0, 0.0]
        v[axis] = flipped ? -1 : 1
        return Vector3(x: v[0], y: v[1], z: v[2])
    }

    public var keepBelow: Double { flipped ? -offset : offset }

    public func keeps(_ p: Point3) -> Bool {
        let n = normal
        return n.x * p.x + n.y * p.y + n.z * p.z <= keepBelow + 1e-9
    }
}

extension Document {
    /// Folders that still exist, in the order made.
    public var orderedFolders: [FolderID] { folderOrder.filter { folders[$0] != nil } }

    /// The folders directly inside `parent` (nil: at the top level), in order.
    public func childFolders(of parent: FolderID?) -> [FolderID] {
        orderedFolders.filter { folderParent[$0] == parent }
    }

    /// `folder` and every folder it's inside, innermost first.
    public func folderAncestry(_ folder: FolderID) -> [FolderID] {
        var chain: [FolderID] = []
        var current: FolderID? = folder
        while let id = current, folders[id] != nil, !chain.contains(id) {
            chain.append(id)
            current = folderParent[id]
        }
        return chain
    }

    /// Whether `folder` is hidden, itself or by a folder it's inside (U12).
    public func isFolderHidden(_ folder: FolderID) -> Bool {
        folderAncestry(folder).contains { folders[$0]?.isHidden ?? false }
    }

    /// The bodies in `folder` (nil: not in any), in display order.
    public func bodies(inFolder folder: FolderID?) -> [BodySummary] {
        bodies.filter { bodyFolder[$0.base] == folder }
    }

    /// The sketches in `folder` (nil: not in any), in the order made (U12).
    public func sketches(inFolder folder: FolderID?) -> [SketchID] {
        orderedSketchIDs.filter { sketchFolder[$0] == folder }
    }

    /// The construction planes in `folder` (nil: not in any) (U12).
    public func planes(inFolder folder: FolderID?) -> [DatumID] {
        userPlanes.filter { planeFolder[$0] == folder }
    }

    /// Whether `body` is hidden by its folder or one it's inside (its own eye may be open).
    public func isHiddenByFolder(_ body: BodySummary) -> Bool {
        bodyFolder[body.base].map(isFolderHidden) ?? false
    }

    /// Whether a construction plane is hidden by its folder (U12).
    public func isPlaneHiddenByFolder(_ plane: DatumID) -> Bool {
        planeFolder[plane].map(isFolderHidden) ?? false
    }

    @discardableResult
    public mutating func addFolder(name: String? = nil, containing bases: [NodeID] = [], in parent: FolderID? = nil) -> FolderID {
        let id = FolderID()
        folders[id] = Folder(name: name ?? "Folder \(orderedFolders.count + 1)")
        folderOrder.append(id)
        if let parent, folders[parent] != nil { folderParent[id] = parent }
        for base in bases { bodyFolder[base] = id }
        return id
    }

    public mutating func renameFolder(_ id: FolderID, to name: String) {
        folders[id]?.name = name
    }

    public mutating func setFolderHidden(_ hidden: Bool, _ id: FolderID) {
        folders[id]?.isHidden = hidden
    }

    /// Puts a body (by base) in a folder, or (nil) back at the top level.
    public mutating func move(body base: NodeID, toFolder folder: FolderID?) {
        if let folder, folders[folder] == nil { return }
        bodyFolder[base] = folder
    }

    /// Puts a sketch in a folder, or (nil) back at the top level (U12).
    public mutating func move(sketch id: SketchID, toFolder folder: FolderID?) {
        if let folder, folders[folder] == nil { return }
        sketchFolder[id] = folder
    }

    /// Puts a construction plane in a folder, or (nil) back at the top level (U12).
    public mutating func move(plane id: DatumID, toFolder folder: FolderID?) {
        if let folder, folders[folder] == nil { return }
        planeFolder[id] = folder
    }

    /// Puts a folder inside another (nil: the top level). False -- and no
    /// change -- if that would put it inside itself (U12).
    @discardableResult
    public mutating func move(folder id: FolderID, into parent: FolderID?) -> Bool {
        guard folders[id] != nil else { return false }
        if let parent {
            guard folders[parent] != nil, !folderAncestry(parent).contains(id) else { return false }
        }
        folderParent[id] = parent
        return true
    }

    /// Removes a folder; what was in it -- bodies, sketches, planes and
    /// folders -- moves up to the folder it was in (or the top level).
    public mutating func deleteFolder(_ id: FolderID) {
        let parent = folderParent[id]
        folders[id] = nil
        folderOrder.removeAll { $0 == id }
        folderParent[id] = nil
        func lift<K: Hashable>(_ map: inout [K: FolderID]) {
            for (key, folder) in map where folder == id { map[key] = parent }
        }
        lift(&bodyFolder)
        lift(&sketchFolder)
        lift(&planeFolder)
        lift(&folderParent)
    }

    /// Drops folder memberships of things that no longer exist.
    mutating func pruneFolders() {
        let bases = Set(bodies.map(\.base))
        bodyFolder = bodyFolder.filter { bases.contains($0.key) && folders[$0.value] != nil }
        sketchFolder = sketchFolder.filter { sketches[$0.key] != nil && folders[$0.value] != nil }
        planeFolder = planeFolder.filter { datums[$0.key] != nil && folders[$0.value] != nil }
        folderParent = folderParent.filter { folders[$0.key] != nil && folders[$0.value] != nil }
    }
}
