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

    public init(axis: Int, offset: Double, flipped: Bool = false) {
        self.axis = axis
        self.offset = offset
        self.flipped = flipped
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

    /// The bodies in `folder` (nil: not in any), in display order.
    public func bodies(inFolder folder: FolderID?) -> [BodySummary] {
        bodies.filter { bodyFolder[$0.base] == folder }
    }

    /// Whether `body` is hidden by its folder (its own eye may be open).
    public func isHiddenByFolder(_ body: BodySummary) -> Bool {
        bodyFolder[body.base].flatMap { folders[$0]?.isHidden } ?? false
    }

    @discardableResult
    public mutating func addFolder(name: String? = nil, containing bases: [NodeID] = []) -> FolderID {
        let id = FolderID()
        folders[id] = Folder(name: name ?? "Folder \(orderedFolders.count + 1)")
        folderOrder.append(id)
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

    /// Removes a folder; its bodies stay, at the top level.
    public mutating func deleteFolder(_ id: FolderID) {
        folders[id] = nil
        folderOrder.removeAll { $0 == id }
        bodyFolder = bodyFolder.filter { $0.value != id }
    }

    /// Drops folder memberships of bodies that no longer exist.
    mutating func pruneFolders() {
        let bases = Set(bodies.map(\.base))
        bodyFolder = bodyFolder.filter { bases.contains($0.key) && folders[$0.value] != nil }
    }
}
