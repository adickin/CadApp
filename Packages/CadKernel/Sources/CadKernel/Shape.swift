import COCCTBridge

/// Swift-owned handle to an evaluated OCCT shape. Never persisted (see
/// cad-app-design.md's "one rule": the document holds parameters, never
/// evaluated geometry) -- this is purely the runtime result of translating
/// a document/operation through the kernel.
public final class Shape {
    // KShape is an opaque (never-defined) C struct, so Swift's ClangImporter
    // gives us OpaquePointer for `KShape*`, not UnsafeMutablePointer<KShape>
    // -- same convention as sqlite3* etc.
    let handle: OpaquePointer

    init(handle: OpaquePointer) {
        self.handle = handle
    }

    deinit {
        k_release_shape(handle)
    }

    /// A unit-cube-ish box with one corner at the origin, `size` millimetres
    /// per edge. Never fails (matches k_make_box's contract).
    public static func box(dx: Double, dy: Double, dz: Double) -> Shape {
        // k_make_box only returns nil for pathological inputs (e.g. all-zero
        // dimensions); Phase 1 doesn't yet validate params before calling in,
        // so surface that as a crash rather than a silently-wrong empty box.
        guard let raw = k_make_box(dx, dy, dz) else {
            fatalError("k_make_box failed for dx=\(dx) dy=\(dy) dz=\(dz)")
        }
        return Shape(handle: raw)
    }

    /// Fillets every edge of this shape. Phase 1 shortcut for
    /// `EdgeFilter.all` (cad-app-design.md SS3.4) -- full `JunctionRef`
    /// resolution against a document graph is Phase 2.
    public func filletingAllEdges(radius: Double) throws -> Shape {
        var outHandle: OpaquePointer?
        let result = k_fillet_all_edges(handle, radius, &outHandle)
        try check(result)
        guard let outHandle else {
            throw KernelError(message: "k_fillet_all_edges reported success but returned no shape")
        }
        return Shape(handle: outHandle)
    }

    public func tessellated(deflection: Double) throws -> Mesh {
        var meshOut = KMeshOut()
        let result = k_tessellate(handle, deflection, &meshOut)
        try check(result)
        defer { k_free_mesh(&meshOut) }
        return Mesh(copying: meshOut)
    }

    public func exportSTEP(to path: String) throws {
        try check(k_export_step(handle, path))
    }

    public func exportSTL(to path: String, deflection: Double) throws {
        try check(k_export_stl(handle, deflection, path))
    }
}
