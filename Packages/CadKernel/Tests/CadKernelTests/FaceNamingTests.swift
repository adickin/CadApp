import XCTest
@testable import CadKernel

/// From the selection sweep after "pick all top 4 edges": faces were named
/// by their centre of mass, which isn't on a face with a hole in it; and a
/// Mirror about its own face made a step that depended on itself.
final class FaceNamingTests: XCTestCase {
    private func box(_ x: Double, _ y: Double, _ z: Double, at o: (Double, Double, Double) = (0, 0, 0)) throws -> Shape {
        try Shape.box(dx: x, dy: y, dz: z).transformed(by: .translation(dx: o.0, dy: o.1, dz: o.2))
    }

    /// A 40x40x10 plate with a 20x20x2 pocket in its top: the top face's centre
    /// of mass is over the pocket, nearer the pocket's floor than the top.
    func testAFaceRoundAPocketIsNamedByAPointOnIt() throws {
        let plate = try Shape.boolean(.subtract, target: box(40, 40, 10), tool: box(20, 20, 2, at: (10, 10, 8))).shape
        let up = Vector3(x: 0, y: 0, z: 1)
        let top = try (0..<plate.faceCount).first { i in
            guard let p = try? plate.planarFace(at: i) else { return false }
            return abs(p.origin.z - 10) < 1e-6 && p.normal.z > 0.99
        }.map { $0 }
        let topIndex = try XCTUnwrap(top, "the plate's top face")
        let centroid = try plate.planarFace(at: topIndex).origin
        XCTAssertNotEqual(try plate.planarFace(nearestTo: centroid, facing: up).faceIndex, topIndex,
                          "the old name: its centre of mass finds the pocket floor")
        let named = try plate.pointInFace(at: topIndex)
        XCTAssertEqual(named.z, 10, accuracy: 1e-6, "on the top")
        XCTAssertFalse((10...30).contains(named.x) && (10...30).contains(named.y), "not over the pocket")
        XCTAssertEqual(try plate.planarFace(nearestTo: named, facing: up).faceIndex, topIndex, "and it finds the top")
    }

    /// Every face of a pocketed plate and of a tube, named by its point, is found again.
    func testEveryFaceIsFoundAgainFromItsName() throws {
        let plate = try Shape.boolean(.subtract, target: box(40, 40, 10), tool: box(20, 20, 2, at: (10, 10, 8))).shape
        let outer = try Shape.cylinder(base: Point3(x: 0, y: 0, z: 0), axis: Vector3(x: 0, y: 0, z: 1), radius: 10, height: 20)
        let inner = try Shape.cylinder(base: Point3(x: 0, y: 0, z: -1), axis: Vector3(x: 0, y: 0, z: 1), radius: 5, height: 22)
        let tube = try Shape.boolean(.subtract, target: outer, tool: inner).shape
        for shape in [plate, tube] {
            for i in 0..<shape.faceCount {
                let normal = (try? shape.planarFace(at: i))?.normal
                let p = try shape.pointInFace(at: i)
                XCTAssertEqual(try shape.faceIndex(nearestTo: p, normal: normal), i, "face \(i)")
            }
        }
    }

    func testACylindersSeamIsNotDrawn() throws {
        let cylinder = try Shape.cylinder(base: Point3(x: 0, y: 0, z: 0), axis: Vector3(x: 0, y: 0, z: 1), radius: 10, height: 20)
        let drawn = try cylinder.edgePolylines(deflection: 0.1).polylines
        XCTAssertEqual(drawn.count, 2, "its two rims, not the seam line between them")
    }

    func testSTLIsBinary() throws {
        let path = NSTemporaryDirectory() + "binary-\(UUID().uuidString).stl"
        try box(10, 10, 10).exportSTL(to: path, deflection: 0.1)
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        XCTAssertFalse(String(decoding: data.prefix(6), as: UTF8.self) == "solid ", "not the ASCII form")
        XCTAssertEqual(data.count, 84 + 50 * 12, "a binary STL: header, count, 12 triangles")
    }

    func testABoxOfNoSizeDoesNotStopTheApp() {
        _ = Shape.box(dx: 10, dy: 0, dz: 5) // was a fatalError
    }

    /// A step whose reference is itself fails as a cycle -- it overflowed the stack.
    func testAStepThatNamesItselfIsACycleNotACrash() async throws {
        let boxNode = Node(operation: .box(origin: .zero, size: Vector3(x: 10, y: 10, z: 10), datum: BuiltInDatum.worldXY))
        let mirrorID = NodeID()
        let mirror = Node(id: mirrorID, operation: .mirror(node: boxNode.id, origin: Point3(x: 10, y: 0, z: 0),
            normal: Vector3(x: 1, y: 0, z: 0), keepOriginal: true,
            reference: .face(node: mirrorID, point: Point3(x: 10, y: 5, z: 5), normal: Vector3(x: 1, y: 0, z: 0))))
        var document = Document()
        document.add(boxNode)
        document.add(mirror, addAsRoot: false)
        let result = await Evaluator().evaluate(document)
        XCTAssertNil(result.shape(for: mirrorID), "it fails")
        XCTAssertNotNil(result.shape(for: boxNode.id), "and the box is still there")
    }
}
