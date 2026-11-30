import XCTest
@testable import CadKernel

/// HANDOFF 6.6.3: 3MF and OBJ from a body's mesh.
final class MeshExportTests: XCTestCase {
    private func boxMesh() throws -> Mesh {
        try Shape.box(dx: 40, dy: 30, dz: 20).copied().tessellated(deflection: 0.1)
    }

    /// Welded, a box is a closed solid: 8 corners, 12 triangles, every edge
    /// shared by exactly two of them (what a slicer needs).
    func testWeldingMakesAClosedSolid() throws {
        let (vertices, triangles) = MeshExport.welded(try boxMesh())
        XCTAssertEqual(vertices.count, 8)
        XCTAssertEqual(triangles.count, 12)
        var edges: [SIMD2<Int>: Int] = [:]
        for t in triangles {
            for (a, b) in [(t.x, t.y), (t.y, t.z), (t.z, t.x)] { edges[SIMD2(min(a, b), max(a, b)), default: 0] += 1 }
        }
        XCTAssertTrue(edges.values.allSatisfy { $0 == 2 }, "watertight")
    }

    /// A cylinder too (curved faces share their seam and rims).
    func testACylinderIsWatertight() throws {
        let mesh = try Shape.cylinder(base: .zero, axis: Vector3(x: 0, y: 0, z: 1), radius: 10, height: 20).copied().tessellated(deflection: 0.1)
        let (_, triangles) = MeshExport.welded(mesh)
        var edges: [SIMD2<Int>: Int] = [:]
        for t in triangles {
            for (a, b) in [(t.x, t.y), (t.y, t.z), (t.z, t.x)] { edges[SIMD2(min(a, b), max(a, b)), default: 0] += 1 }
        }
        XCTAssertTrue(edges.values.allSatisfy { $0 == 2 }, "watertight: \(edges.values.filter { $0 != 2 }.count) open edges")
    }

    /// The 3MF is a valid zip holding the package's three parts, the model in
    /// millimetres with the part's name.
    func testThreeMFPackage() throws {
        let data = MeshExport.threeMF([.init(name: "Body <1>", mesh: try boxMesh())])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("box-\(UUID().uuidString).3mf")
        defer { try? FileManager.default.removeItem(at: url) }
        try data.write(to: url)
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-p", url.path, "3D/3dmodel.model"]
        let pipe = Pipe()
        unzip.standardOutput = pipe
        try unzip.run()
        let model = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        unzip.waitUntilExit()
        XCTAssertEqual(unzip.terminationStatus, 0, "a valid zip")
        XCTAssertTrue(model.contains("unit=\"millimeter\""))
        XCTAssertTrue(model.contains("name=\"Body &lt;1&gt;\""))
        XCTAssertEqual(model.components(separatedBy: "<triangle ").count - 1, 12)

        let test = Process()
        test.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        test.arguments = ["-tq", url.path]
        try test.run()
        test.waitUntilExit()
        XCTAssertEqual(test.terminationStatus, 0, "CRCs check out")
    }

    func testOBJ() throws {
        let text = MeshExport.obj([.init(name: "A", mesh: try boxMesh()), .init(name: "B", mesh: try boxMesh())])
        XCTAssertEqual(text.components(separatedBy: "\nv ").count - 1, 16)
        XCTAssertEqual(text.components(separatedBy: "\nf ").count - 1, 24)
        XCTAssertTrue(text.contains("f 9 ") || text.contains(" 9 ") || text.contains(" 9\n"), "the second part's faces index past the first's vertices")
    }
}
