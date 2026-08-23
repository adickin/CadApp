import XCTest
@testable import CadKernel

final class DocumentTests: XCTestCase {
    func testJSONRoundTrip() throws {
        let boxNode = Node(operation: .box(size: Vector3(x: 40, y: 30, z: 20)))
        let filletNode = Node(operation: .filletAllEdges(input: boxNode.id, radius: 3))
        var document = Document(nodes: [boxNode, filletNode])
        document.root = filletNode.id

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        let data = try encoder.encode(document)

        let decoded = try JSONDecoder().decode(Document.self, from: data)

        XCTAssertEqual(decoded, document)
        XCTAssertEqual(decoded.root, filletNode.id)
        XCTAssertEqual(decoded.nodes.count, 2)
        XCTAssertEqual(decoded.node(boxNode.id)?.operation, .box(size: Vector3(x: 40, y: 30, z: 20)))
    }

    func testEvaluatesBoxAndFilletChain() throws {
        let boxNode = Node(operation: .box(size: Vector3(x: 40, y: 30, z: 20)))
        let filletNode = Node(operation: .filletAllEdges(input: boxNode.id, radius: 3))
        var document = Document(nodes: [boxNode, filletNode])
        document.root = filletNode.id

        let shape = try Evaluator.evaluateRoot(document)
        let mesh = try shape.tessellated(deflection: 0.1)

        XCTAssertGreaterThan(mesh.vertexCount, 0)
        XCTAssertGreaterThan(mesh.triangleCount, 0)
    }

    func testMissingRootThrows() {
        let document = Document()
        XCTAssertThrowsError(try Evaluator.evaluateRoot(document)) { error in
            guard case EvaluationError.noRoot = error else {
                XCTFail("expected .noRoot, got \(error)")
                return
            }
        }
    }
}
