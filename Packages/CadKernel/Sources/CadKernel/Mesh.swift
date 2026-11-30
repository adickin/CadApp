import simd
import COCCTBridge

/// Flat triangle mesh for the Metal renderer. `faceIds[i]` is the face
/// index (cad-app-design.md SS6.2's ID-buffer picking) that vertex `i`
/// belongs to -- one entry per vertex, parallel to `vertices`.
public struct Mesh: Sendable {
    public let vertices: [Float]   // xyz, 3 floats per vertex
    public let indices: [UInt32]   // 3 indices per triangle
    public let faceIds: [UInt32]   // one per vertex, parallel to `vertices`
    /// The surface's unit normal at each vertex, xyz (U13: smooth shading);
    /// empty when not known (section caps), and the renderer shades flat.
    public let normals: [Float]

    public var vertexCount: Int { vertices.count / 3 }
    public var triangleCount: Int { indices.count / 3 }

    /// An empty mesh -- ROADMAP.md Phase 5: `AppModel` publishes this (not
    /// `nil`) when there's genuinely no shape to display (e.g. every feature
    /// deleted), since the renderer only clears its GPU buffers when it's
    /// actually told to update with an empty mesh, not when handed nothing
    /// at all.
    public static let empty = Mesh(vertices: [], indices: [], faceIds: [])

    public init(vertices: [Float], indices: [UInt32], faceIds: [UInt32], normals: [Float] = []) {
        self.vertices = vertices
        self.indices = indices
        self.faceIds = faceIds
        self.normals = normals
    }

    init(copying meshOut: KMeshOut) {
        if meshOut.vertexCount > 0, let src = meshOut.vertices {
            vertices = Array(UnsafeBufferPointer(start: src, count: Int(meshOut.vertexCount) * 3))
        } else {
            vertices = []
        }
        if meshOut.indexCount > 0, let src = meshOut.indices {
            indices = Array(UnsafeBufferPointer(start: src, count: Int(meshOut.indexCount)))
        } else {
            indices = []
        }
        if meshOut.vertexCount > 0, let src = meshOut.faceIds {
            faceIds = Array(UnsafeBufferPointer(start: src, count: Int(meshOut.vertexCount)))
        } else {
            faceIds = []
        }
        if meshOut.vertexCount > 0, let src = meshOut.normals {
            normals = Array(UnsafeBufferPointer(start: src, count: Int(meshOut.vertexCount) * 3))
        } else {
            normals = []
        }
    }
}

/// Pulled edge polylines for wide-line rendering and edge-ID picking
/// (cad-app-design.md SS6.1/SS6.2). One `Polyline` per drawable edge of the
/// shape; `edgeIndex` is the same enumeration every other edge-indexed
/// `Shape` API uses (`classifyEdgeConvexity`, `filleted(edges:)`, etc.), so
/// an edge picked off screen is already a valid `EdgeFilter`/fillet input.
public struct EdgePolylines: Sendable {
    public struct Polyline: Sendable {
        public let points: [Float]   // xyz, tightly packed
        public let edgeIndex: Int

        public var pointCount: Int { points.count / 3 }

        /// The point halfway along the edge, by length -- what names the
        /// edge in a selection (`SelectionItem.edge`), so it has to be on
        /// this edge and on no other. (The middle *vertex* it used to be is,
        /// for a straight edge drawn as its two ends, an end: a corner three
        /// edges share -- two edges then named the same, a tap on the second
        /// took the first out, and the highlight lit whichever came first.)
        public var midpoint: Point3 {
            let n = pointCount
            guard n > 0 else { return .zero }
            func at(_ i: Int) -> SIMD3<Double> {
                SIMD3(Double(points[i * 3]), Double(points[i * 3 + 1]), Double(points[i * 3 + 2]))
            }
            var lengths: [Double] = []
            for i in 0..<(n - 1) { lengths.append(simd_length(at(i + 1) - at(i))) }
            let total = lengths.reduce(0, +)
            guard total > 0 else { let p = at(0); return Point3(x: p.x, y: p.y, z: p.z) }
            var left = total / 2
            for (i, l) in lengths.enumerated() {
                if left <= l, l > 0 {
                    let p = at(i) + (at(i + 1) - at(i)) * (left / l)
                    return Point3(x: p.x, y: p.y, z: p.z)
                }
                left -= l
            }
            let p = at(n - 1)
            return Point3(x: p.x, y: p.y, z: p.z)
        }

        /// Public so the App layer can renumber edges when it concatenates
        /// several shapes' polylines for display (ROADMAP.md Phase 6a's
        /// tip-plus-staged-bodies view) -- the only reason to build one of
        /// these outside the `KEdgePolylinesOut` bridge.
        public init(points: [Float], edgeIndex: Int) {
            self.points = points
            self.edgeIndex = edgeIndex
        }
    }

    public let polylines: [Polyline]

    /// See `Mesh.empty`'s doc comment -- same reasoning, same fix.
    public static let empty = EdgePolylines(polylines: [])

    public init(polylines: [Polyline]) {
        self.polylines = polylines
    }

    init(copying out: KEdgePolylinesOut) {
        guard out.polylineCount > 0, let pointsSrc = out.points,
              let startSrc = out.polylineStart, let lengthSrc = out.polylineLength,
              let edgeIndexSrc = out.polylineEdgeIndex else {
            polylines = []
            return
        }
        let allPoints = UnsafeBufferPointer(start: pointsSrc, count: Int(out.pointCount) * 3)
        let starts = UnsafeBufferPointer(start: startSrc, count: Int(out.polylineCount))
        let lengths = UnsafeBufferPointer(start: lengthSrc, count: Int(out.polylineCount))
        let edgeIndices = UnsafeBufferPointer(start: edgeIndexSrc, count: Int(out.polylineCount))

        polylines = (0..<Int(out.polylineCount)).map { i in
            let start = Int(starts[i]) * 3
            let length = Int(lengths[i]) * 3
            let points = Array(allPoints[start..<(start + length)])
            return Polyline(points: points, edgeIndex: Int(edgeIndices[i]))
        }
    }
}
