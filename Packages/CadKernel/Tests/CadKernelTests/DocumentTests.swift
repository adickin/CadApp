import XCTest
@testable import CadKernel

final class DocumentTests: XCTestCase {
    func testJSONRoundTrip() throws {
        let boxNode = Node(operation: .box(
            origin: Point3(x: 0, y: 0, z: 0),
            size: Vector3(x: 40, y: 30, z: 20),
            datum: BuiltInDatum.worldXY
        ))
        let filletNode = Node(operation: .fillet(
            junction: .selection(node: boxNode.id, filter: .all),
            radius: 3
        ))

        var document = Document()
        document.add(boxNode, addAsRoot: false)
        document.add(filletNode)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        let data = try encoder.encode(document)

        let decoded = try JSONDecoder().decode(Document.self, from: data)

        XCTAssertEqual(decoded, document)
        XCTAssertEqual(decoded.roots, [filletNode.id])
        XCTAssertEqual(decoded.nodes.count, 2)
        XCTAssertEqual(decoded.node(boxNode.id)?.operation, boxNode.operation)
        XCTAssertEqual(decoded.datums, BuiltInDatum.all)
        XCTAssertTrue(decoded.sketches.isEmpty)
    }

    func testEveryOperationCaseRoundTripsThroughJSON() throws {
        let a = NodeID()
        let b = NodeID()
        let sketch = SketchID()

        let operations: [CadKernel.Operation] = [
            .box(origin: Point3(x: 1, y: 2, z: 3), size: Vector3(x: 4, y: 5, z: 6), datum: BuiltInDatum.worldXY),
            .cylinder(base: Point3(x: 0, y: 0, z: 0), axis: Vector3(x: 0, y: 0, z: 1), radius: 5, height: 10),
            .extrude(sketch: sketch, region: nil, distance: 12, direction: .symmetric),
            .revolve(sketch: sketch, region: nil, axis: .datum(BuiltInDatum.worldXZ), angle: 90),
            .boolean(op: .subtract, target: a, tool: b),
            .fillet(junction: .between(a, b), radius: 2),
            .fillet(junction: .selection(node: a, filter: .nearPoint(Point3(x: 1, y: 1, z: 1), tolerance: 0.5)), radius: 1),
            .chamfer(junction: .selection(node: a, filter: .tangentChainFrom(seedPoint: .zero)), distance: 1, angle: 30),
            .chamfer(junction: .selection(node: a, filter: .parallelTo(Vector3(x: 0, y: 0, z: 1))), distance: 1, angle: nil),
            .transform(node: a, matrix: .identity),
        ]

        for operation in operations {
            let node = Node(operation: operation)
            let data = try JSONEncoder().encode(node)
            let decoded = try JSONDecoder().decode(Node.self, from: data)
            XCTAssertEqual(decoded.operation, operation)
        }
    }

    func testNodeInputsDerivedFromOperation() {
        let a = NodeID()
        let b = NodeID()

        XCTAssertEqual(Node(operation: .boolean(op: .union, target: a, tool: b)).inputs, [a, b])
        XCTAssertEqual(Node(operation: .fillet(junction: .between(a, b), radius: 1)).inputs, [a, b])
        XCTAssertEqual(Node(operation: .fillet(junction: .selection(node: a, filter: .all), radius: 1)).inputs, [a])
        XCTAssertEqual(Node(operation: .transform(node: a, matrix: .identity)).inputs, [a])
        XCTAssertEqual(Node(operation: .box(origin: .zero, size: Vector3(x: 1, y: 1, z: 1), datum: BuiltInDatum.worldXY)).inputs, [])
    }

    func testEvaluatesBoxAndFilletChain() async throws {
        let boxNode = Node(operation: .box(
            origin: Point3(x: 0, y: 0, z: 0),
            size: Vector3(x: 40, y: 30, z: 20),
            datum: BuiltInDatum.worldXY
        ))
        let filletNode = Node(operation: .fillet(
            junction: .selection(node: boxNode.id, filter: .all),
            radius: 3
        ))

        var document = Document()
        document.add(boxNode, addAsRoot: false)
        document.add(filletNode)

        let evaluator = Evaluator()
        let shape = try await evaluator.evaluate(document, node: filletNode.id)
        let mesh = try shape.tessellated(deflection: 0.1)

        XCTAssertGreaterThan(mesh.vertexCount, 0)
        XCTAssertGreaterThan(mesh.triangleCount, 0)
    }

    func testMissingNodeThrows() async {
        let document = Document()
        let evaluator = Evaluator()
        do {
            _ = try await evaluator.evaluate(document, node: NodeID())
            XCTFail("expected missingNode to throw")
        } catch let error as EvaluationError {
            guard case .missingNode = error else {
                XCTFail("expected .missingNode, got \(error)")
                return
            }
        } catch {
            XCTFail("expected EvaluationError, got \(error)")
        }
    }

    func testExtrudeOfMissingSketchFailsWithMissingSketch() async {
        // Phase 4 (ROADMAP.md): extrude/revolve are implemented now --
        // referencing a SketchID absent from Document.sketches is a real
        // error (.missingSketch), not .notYetImplemented. Golden-shape
        // extrude/revolve tests live in EvaluatorTests.swift.
        let sketchID = SketchID()
        let node = Node(operation: .extrude(sketch: sketchID, region: nil, distance: 10, direction: .positive))
        var document = Document()
        document.add(node)

        let evaluator = Evaluator()
        do {
            _ = try await evaluator.evaluate(document, node: node.id)
            XCTFail("expected .missingSketch to throw")
        } catch let error as EvaluationError {
            guard case .missingSketch(let id) = error else {
                XCTFail("expected .missingSketch, got \(error)")
                return
            }
            XCTAssertEqual(id, sketchID)
        } catch {
            XCTFail("expected EvaluationError, got \(error)")
        }
    }
}

final class UUIDOrderTests: XCTestCase {
    /// Byte order is string order: sorted ids (sketch order in files, glyph
    /// layout) come out exactly as they did when sorted by `uuidString`.
    func testByteOrderIsStringOrder() {
        let ids = (0..<500).map { _ in UUID() }
        XCTAssertEqual(ids.sorted { $0.isOrdered(before: $1) }, ids.sorted { $0.uuidString < $1.uuidString })
    }
}
