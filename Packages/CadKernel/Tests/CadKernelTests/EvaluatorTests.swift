import XCTest
@testable import CadKernel

/// cad-app-design.md SS4.6: "a node re-evaluates iff its own params or any
/// ancestor's output changed." `Shape` is a class, so object identity
/// (`===`) across two `evaluate()` calls on the *same* `Evaluator` is a
/// clean black-box signal: a cache hit returns the literal cached instance,
/// a recompute allocates a fresh one via a fresh OCCT call.
final class EvaluatorTests: XCTestCase {
    private func chainDocument(boxSize: Vector3, translateX: Double) -> (document: Document, boxID: NodeID, transformID: NodeID) {
        let boxNode = Node(operation: .box(origin: .zero, size: boxSize, datum: BuiltInDatum.worldXY))
        let transformNode = Node(operation: .transform(node: boxNode.id, matrix: Matrix4(m: [
            1, 0, 0, translateX,
            0, 1, 0, 0,
            0, 0, 1, 0,
            0, 0, 0, 1,
        ])))
        var document = Document()
        document.add(boxNode, addAsRoot: false)
        document.add(transformNode)
        return (document, boxNode.id, transformNode.id)
    }

    func testUnchangedUpstreamNodeIsReusedFromCache() async throws {
        let evaluator = Evaluator()
        let (doc1, boxID, transformID) = chainDocument(boxSize: Vector3(x: 10, y: 10, z: 10), translateX: 5)

        let result1 = await evaluator.evaluate(doc1)
        let box1 = try XCTUnwrap(result1.shape(for: boxID))
        let transform1 = try XCTUnwrap(result1.shape(for: transformID))

        // Only the downstream transform's parameter changes; the box's own
        // operation is byte-for-byte identical.
        var doc2 = doc1
        doc2.nodes[transformID]?.operation = .transform(node: boxID, matrix: Matrix4(m: [
            1, 0, 0, 99,
            0, 1, 0, 0,
            0, 0, 1, 0,
            0, 0, 0, 1,
        ]))

        let result2 = await evaluator.evaluate(doc2)
        let box2 = try XCTUnwrap(result2.shape(for: boxID))
        let transform2 = try XCTUnwrap(result2.shape(for: transformID))

        XCTAssertTrue(box1 === box2, "the box node didn't change and should be served from cache")
        XCTAssertFalse(transform1 === transform2, "the transform node's own params changed and must recompute")
    }

    func testChangingUpstreamNodeInvalidatesDownstream() async throws {
        let evaluator = Evaluator()
        let (doc1, boxID, transformID) = chainDocument(boxSize: Vector3(x: 10, y: 10, z: 10), translateX: 5)

        let result1 = await evaluator.evaluate(doc1)
        let transform1 = try XCTUnwrap(result1.shape(for: transformID))

        // Only the upstream box's own size changes; the transform node's
        // operation is untouched, but it depends on the box's output.
        var doc2 = doc1
        doc2.nodes[boxID]?.operation = .box(origin: .zero, size: Vector3(x: 20, y: 10, z: 10), datum: BuiltInDatum.worldXY)

        let result2 = await evaluator.evaluate(doc2)
        let transform2 = try XCTUnwrap(result2.shape(for: transformID))

        XCTAssertFalse(transform1 === transform2, "the transform's upstream box changed, so it must re-evaluate too")
    }

    func testUnrelatedSiblingIsUnaffected() async throws {
        let evaluator = Evaluator()
        let boxA = Node(operation: .box(origin: .zero, size: Vector3(x: 10, y: 10, z: 10), datum: BuiltInDatum.worldXY))
        let boxB = Node(operation: .box(origin: .zero, size: Vector3(x: 5, y: 5, z: 5), datum: BuiltInDatum.worldXY))
        var document = Document()
        document.add(boxA)
        document.add(boxB)

        let result1 = await evaluator.evaluate(document)
        let a1 = try XCTUnwrap(result1.shape(for: boxA.id))

        document.nodes[boxB.id]?.operation = .box(origin: .zero, size: Vector3(x: 6, y: 5, z: 5), datum: BuiltInDatum.worldXY)
        let result2 = await evaluator.evaluate(document)
        let a2 = try XCTUnwrap(result2.shape(for: boxA.id))

        XCTAssertTrue(a1 === a2, "an unrelated sibling's change must not invalidate this node's cache entry")
    }
}
