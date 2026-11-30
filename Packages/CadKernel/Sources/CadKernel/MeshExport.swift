import Foundation

/// Mesh files for printing and other apps (HANDOFF 6.6.3): 3MF -- what
/// slicers prefer (units, names, one object per body) -- and OBJ. OCCT has
/// no 3MF writer, and both are simple enough to write from a `Mesh`.
///
/// A body's `Mesh` repeats each vertex once per face it's on (for flat
/// shading); the files want one solid, so vertices are welded by position
/// first -- a slicer reads unshared vertices as a mesh full of holes.
public enum MeshExport {
    public struct Part {
        public var name: String
        public var mesh: Mesh
        public init(name: String, mesh: Mesh) {
            self.name = name
            self.mesh = mesh
        }
    }

    /// One shared vertex per position (to `tolerance` mm), and the triangles
    /// between them, degenerate ones dropped.
    public static func welded(_ mesh: Mesh, tolerance: Double = 1e-5) -> (vertices: [SIMD3<Double>], triangles: [SIMD3<Int>]) {
        var index: [SIMD3<Int64>: Int] = [:]
        var vertices: [SIMD3<Double>] = []
        var remap = [Int](repeating: 0, count: mesh.vertexCount)
        for v in 0..<mesh.vertexCount {
            let p = SIMD3<Double>(Double(mesh.vertices[v * 3]), Double(mesh.vertices[v * 3 + 1]), Double(mesh.vertices[v * 3 + 2]))
            let key = SIMD3<Int64>(Int64((p.x / tolerance).rounded()), Int64((p.y / tolerance).rounded()), Int64((p.z / tolerance).rounded()))
            if let existing = index[key] {
                remap[v] = existing
            } else {
                index[key] = vertices.count
                remap[v] = vertices.count
                vertices.append(p)
            }
        }
        var triangles: [SIMD3<Int>] = []
        triangles.reserveCapacity(mesh.triangleCount)
        for t in 0..<mesh.triangleCount {
            let a = remap[Int(mesh.indices[t * 3])], b = remap[Int(mesh.indices[t * 3 + 1])], c = remap[Int(mesh.indices[t * 3 + 2])]
            if a != b, b != c, a != c { triangles.append(SIMD3(a, b, c)) }
        }
        return (vertices, triangles)
    }

    // MARK: 3MF

    /// A 3MF package: millimetres, one object per part, named.
    public static func threeMF(_ parts: [Part]) -> Data {
        var model = """
        <?xml version="1.0" encoding="UTF-8"?>
        <model unit="millimeter" xml:lang="en-US" xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02">
        <resources>

        """
        var build = "<build>\n"
        for (i, part) in parts.enumerated() {
            let id = i + 1
            let (vertices, triangles) = welded(part.mesh)
            model += "<object id=\"\(id)\" type=\"model\" name=\"\(xmlEscaped(part.name))\"><mesh><vertices>\n"
            for v in vertices { model += "<vertex x=\"\(number(v.x))\" y=\"\(number(v.y))\" z=\"\(number(v.z))\"/>\n" }
            model += "</vertices><triangles>\n"
            for t in triangles { model += "<triangle v1=\"\(t.x)\" v2=\"\(t.y)\" v3=\"\(t.z)\"/>\n" }
            model += "</triangles></mesh></object>\n"
            build += "<item objectid=\"\(id)\"/>\n"
        }
        model += "</resources>\n" + build + "</build>\n</model>\n"
        let contentTypes = """
        <?xml version="1.0" encoding="UTF-8"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
        <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
        <Default Extension="model" ContentType="application/vnd.ms-package.3dmanufacturing-3dmodel+xml"/>
        </Types>
        """
        let rels = """
        <?xml version="1.0" encoding="UTF-8"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
        <Relationship Target="/3D/3dmodel.model" Id="rel0" Type="http://schemas.microsoft.com/3dmanufacturing/2013/01/3dmodel"/>
        </Relationships>
        """
        return StoredZip.archive([
            ("[Content_Types].xml", Data(contentTypes.utf8)),
            ("_rels/.rels", Data(rels.utf8)),
            ("3D/3dmodel.model", Data(model.utf8)),
        ])
    }

    // MARK: OBJ

    /// Wavefront OBJ, millimetres, a group per part.
    public static func obj(_ parts: [Part]) -> String {
        var out = "# CadApp export, millimetres\n"
        var offset = 0
        for part in parts {
            let (vertices, triangles) = welded(part.mesh)
            out += "o \(part.name.replacingOccurrences(of: "\n", with: " "))\n"
            for v in vertices { out += "v \(number(v.x)) \(number(v.y)) \(number(v.z))\n" }
            for t in triangles { out += "f \(t.x + 1 + offset) \(t.y + 1 + offset) \(t.z + 1 + offset)\n" }
            offset += vertices.count
        }
        return out
    }

    private static func number(_ v: Double) -> String {
        var s = String(format: "%.5f", v)
        while s.contains("."), s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        return s == "-0" ? "0" : s
    }

    private static func xmlEscaped(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }
}

/// A zip of stored (uncompressed) entries -- all a 3MF package needs, and
/// no compression library to link.
enum StoredZip {
    static func archive(_ entries: [(name: String, data: Data)]) -> Data {
        var out = Data()
        var central = Data()
        for entry in entries {
            let name = Data(entry.name.utf8)
            let crc = crc32(entry.data)
            let offset = UInt32(out.count)
            out.append(le32: 0x04034b50)
            out.append(le16: 20); out.append(le16: 0x0800); out.append(le16: 0) // version, UTF-8 names, stored
            out.append(le16: 0); out.append(le16: 0x21) // time, date (1980-01-01)
            out.append(le32: crc); out.append(le32: UInt32(entry.data.count)); out.append(le32: UInt32(entry.data.count))
            out.append(le16: UInt16(name.count)); out.append(le16: 0)
            out.append(name); out.append(entry.data)

            central.append(le32: 0x02014b50)
            central.append(le16: 20); central.append(le16: 20); central.append(le16: 0x0800); central.append(le16: 0)
            central.append(le16: 0); central.append(le16: 0x21)
            central.append(le32: crc); central.append(le32: UInt32(entry.data.count)); central.append(le32: UInt32(entry.data.count))
            central.append(le16: UInt16(name.count)); central.append(le16: 0); central.append(le16: 0)
            central.append(le16: 0); central.append(le16: 0); central.append(le32: 0); central.append(le32: offset)
            central.append(name)
        }
        let centralOffset = UInt32(out.count)
        out.append(central)
        out.append(le32: 0x06054b50)
        out.append(le16: 0); out.append(le16: 0)
        out.append(le16: UInt16(entries.count)); out.append(le16: UInt16(entries.count))
        out.append(le32: UInt32(central.count)); out.append(le32: centralOffset); out.append(le16: 0)
        return out
    }

    private static let table: [UInt32] = (0..<256).map { n -> UInt32 in
        var c = UInt32(n)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func crc32(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xFFFFFFFF
        for byte in data { c = table[Int((c ^ UInt32(byte)) & 0xFF)] ^ (c >> 8) }
        return c ^ 0xFFFFFFFF
    }
}

private extension Data {
    mutating func append(le16 v: UInt16) { Swift.withUnsafeBytes(of: v.littleEndian) { append(contentsOf: $0) } }
    mutating func append(le32 v: UInt32) { Swift.withUnsafeBytes(of: v.littleEndian) { append(contentsOf: $0) } }
}
