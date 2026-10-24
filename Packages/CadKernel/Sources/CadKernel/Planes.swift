import Foundation

/// ROADMAP.md Phase U2: construction planes (UI design doc SS6, Create
/// group) -- datums the user adds, offset from a world plane or a flat face,
/// to sketch on. They live in `Document.datums` beside the three built-in
/// ones, so a sketch on one is a plain `SketchPlaneRef.datum` and evaluates
/// like any other.
///
/// A plane made from a face is placed once, where the face was: it does not
/// follow the face if the body later changes. (A sketch drawn *on the face*
/// does -- `FaceRef`.)
extension Document {
    public static let builtInPlanes: [(id: DatumID, name: String)] = [
        (BuiltInDatum.worldXY, "Top (XY)"),
        (BuiltInDatum.worldXZ, "Front (XZ)"),
        (BuiltInDatum.worldYZ, "Right (YZ)"),
    ]

    /// User planes that still exist, in the order made.
    public var userPlanes: [DatumID] { planeOrder.filter { datums[$0] != nil } }

    public func planeName(_ id: DatumID) -> String {
        if let builtIn = Document.builtInPlanes.first(where: { $0.id == id }) { return builtIn.name }
        if let name = planeNames[id] { return name }
        let index = userPlanes.firstIndex(of: id).map { $0 + 1 } ?? 0
        return "Plane \(index)"
    }

    @discardableResult
    public mutating func addPlane(_ datum: Datum, name: String? = nil) -> DatumID {
        let id = DatumID()
        datums[id] = datum
        planeOrder.append(id)
        planeNames[id] = name ?? "Plane \(userPlanes.count)"
        return id
    }

    public func sketches(onPlane id: DatumID) -> [SketchID] {
        sketches.compactMap { key, sketch in
            if case .datum(id) = sketch.plane { return key }
            return nil
        }
    }

    /// Removes a user plane. Refused (false) for a built-in plane or one a
    /// sketch is drawn on -- that sketch, and whatever it built, would have
    /// nothing left to sit on.
    @discardableResult
    public mutating func removePlane(_ id: DatumID) -> Bool {
        guard planeOrder.contains(id), sketches(onPlane: id).isEmpty else { return false }
        datums[id] = nil
        planeOrder.removeAll { $0 == id }
        planeNames[id] = nil
        return true
    }

    public mutating func renamePlane(_ id: DatumID, to name: String) {
        guard planeOrder.contains(id) else { return }
        planeNames[id] = name
    }
}
