import XCTest
@testable import CadKernel

final class Matrix4Tests: XCTestCase {
    func testTranslationRoundTripsThroughPureTranslation() {
        let t = Matrix4.translation(dx: 15, dy: -2.5, dz: 0)
        XCTAssertEqual(t.pureTranslation, Vector3(x: 15, y: -2.5, z: 0))
    }

    func testPlacementWithRotationIsNotAPureTranslation() {
        let rotated = Matrix4(m: [0, -1, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1])
        XCTAssertNil(rotated.pureTranslation)
    }

    func testTranslationMovesABoxInTheEvaluator() async throws {
        let box = Node(operation: .box(origin: .zero, size: Vector3(x: 10, y: 10, z: 10), datum: BuiltInDatum.worldXY))
        let moved = Node(operation: .transform(node: box.id, matrix: .translation(dx: 15, dy: 0, dz: 0)))
        var doc = Document()
        doc.add(box, addAsRoot: false)
        doc.add(moved)
        let result = await Evaluator().evaluate(doc)
        let shape = try result.shapes[moved.id]!.get()
        let mesh = try shape.tessellated(deflection: 0.1)
        let xs = stride(from: 0, to: mesh.vertices.count, by: 3).map { mesh.vertices[$0] }
        XCTAssertEqual(xs.min()!, 15, accuracy: 1e-3)
        XCTAssertEqual(xs.max()!, 25, accuracy: 1e-3)
    }
}
