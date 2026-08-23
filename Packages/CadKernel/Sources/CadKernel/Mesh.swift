import COCCTBridge

/// Flat triangle mesh for the Metal renderer. Phase 1 keeps this as plain
/// arrays -- no separately-pulled edge polylines yet (cad-app-design.md
/// SS6.1's "biggest visual-quality lever" is renderer-polish-phase work).
public struct Mesh {
    public let vertices: [Float]   // xyz, 3 floats per vertex
    public let indices: [UInt32]   // 3 indices per triangle

    public var vertexCount: Int { vertices.count / 3 }
    public var triangleCount: Int { indices.count / 3 }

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
    }
}
