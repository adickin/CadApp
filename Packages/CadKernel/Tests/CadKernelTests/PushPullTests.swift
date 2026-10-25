import XCTest
@testable import CadKernel

/// ROADMAP.md Phase U5: push/pull a body's flat face with no sketch --
/// golden volumes and bounds, the face reference surviving an upstream
/// edit, and history removal.
final class PushPullTests: XCTestCase {
    private let up = Vector3(x: 0, y: 0, z: 1)

    private func boxDoc(height: Double = 10) -> (Document, NodeID) {
        var doc = Document()
        let box = doc.addBody(.box(origin: .zero, size: Vector3(x: 10, y: 10, z: height), datum: BuiltInDatum.worldXY))
        return (doc, box)
    }

    private func shape(_ id: NodeID, _ doc: Document) async throws -> Shape {
        let result = await Evaluator().evaluate(doc)
        return try XCTUnwrap(result.shape(for: id), "\(String(describing: result.shapes[id]))")
    }

    func testPushingTheTopFaceOutAddsMaterial() async throws {
        var (doc, box) = boxDoc()
        let pushed = try XCTUnwrap(doc.appendStep(.pushPull(node: box, point: Point3(x: 5, y: 5, z: 10), normal: up, distance: 5)))
        let s = try await shape(pushed, doc)
        XCTAssertEqual(s.volume, 1500, accuracy: 1e-6)
        XCTAssertEqual(try s.boundingBox().max.z, 15, accuracy: 1e-6)
        XCTAssertEqual(s.faceCount, 6, "the push merges into the box, no seam faces left")
    }

    func testPullingTheTopFaceInRemovesMaterial() async throws {
        var (doc, box) = boxDoc()
        let pulled = try XCTUnwrap(doc.appendStep(.pushPull(node: box, point: Point3(x: 5, y: 5, z: 10), normal: up, distance: -3)))
        let s = try await shape(pulled, doc)
        XCTAssertEqual(s.volume, 700, accuracy: 1e-6)
        XCTAssertEqual(try s.boundingBox().max.z, 7, accuracy: 1e-6)
    }

    func testASideFace() async throws {
        var (doc, box) = boxDoc()
        let pushed = try XCTUnwrap(doc.appendStep(.pushPull(
            node: box, point: Point3(x: 10, y: 5, z: 5), normal: Vector3(x: 1, y: 0, z: 0), distance: 2.5)))
        let s = try await shape(pushed, doc)
        XCTAssertEqual(try s.boundingBox().max.x, 12.5, accuracy: 1e-6)
    }

    func testZeroDistanceIsTheBodyUnchanged() async throws {
        var (doc, box) = boxDoc()
        let id = try XCTUnwrap(doc.appendStep(.pushPull(node: box, point: Point3(x: 5, y: 5, z: 10), normal: up, distance: 0)))
        let s = try await shape(id, doc)
        XCTAssertEqual(s.volume, 1000, accuracy: 1e-6)
    }

    /// The face is found by point and normal at each evaluation, so making the
    /// box taller still pushes its (new) top.
    func testTheFaceFollowsAnUpstreamResize() async throws {
        var (doc, box) = boxDoc()
        let pushed = try XCTUnwrap(doc.appendStep(.pushPull(node: box, point: Point3(x: 5, y: 5, z: 10), normal: up, distance: 5)))
        doc.replaceOperation(of: box, with: .box(origin: .zero, size: Vector3(x: 10, y: 10, z: 20), datum: BuiltInDatum.worldXY))
        let s = try await shape(pushed, doc)
        XCTAssertEqual(try s.boundingBox().max.z, 25, accuracy: 1e-6)
    }

    func testRemovingThePushPullStepRestoresTheBody() async throws {
        var (doc, box) = boxDoc()
        let pushed = try XCTUnwrap(doc.appendStep(.pushPull(node: box, point: Point3(x: 5, y: 5, z: 10), normal: up, distance: 5)))
        let fillet = try XCTUnwrap(doc.appendStep(.fillet(junction: .selection(node: pushed, filter: .all), radius: 1)))
        doc.removeStep(pushed)
        XCTAssertEqual(doc.nodes[fillet]?.operation, .fillet(junction: .selection(node: box, filter: .all), radius: 1))
        let s = try await shape(fillet, doc)
        XCTAssertEqual(try s.boundingBox().max.z, 10, accuracy: 1e-6)
    }

    func testPushPullRoundTripsThroughJSON() throws {
        let (doc0, box) = boxDoc()
        var doc = doc0
        _ = doc.appendStep(.pushPull(node: box, point: Point3(x: 5, y: 5, z: 10), normal: up, distance: 5))
        XCTAssertEqual(try JSONDecoder().decode(Document.self, from: JSONEncoder().encode(doc)), doc)
    }
}

final class ShapeCopyTests: XCTestCase {
    /// ROADMAP.md U7: tessellation meshes a copy; its face/edge numbering must
    /// match the original's or picks would name the wrong face.
    func testACopyKeepsFaceAndEdgeOrder() throws {
        let box = Shape.box(dx: 3, dy: 4, dz: 5)
        let copy = try box.copied()
        XCTAssertEqual(copy.faceCount, box.faceCount)
        XCTAssertEqual(copy.edgeCount, box.edgeCount)
        for i in 0..<box.faceCount {
            XCTAssertEqual(try copy.planarFace(at: i), try box.planarFace(at: i))
        }
        _ = try copy.tessellated(deflection: 0.1)
        XCTAssertEqual(try box.boundingBox().max.z, 5, accuracy: 1e-6) // geometry bounds include the 1e-7 shape tolerance
    }
}
