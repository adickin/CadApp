import XCTest
@testable import CadKernel

/// cad-app-design.md SS3.4 JunctionRef/EdgeFilter resolution. Two
/// overlapping boxes fused via `.boolean(.union, ...)` is the one fixture
/// used throughout: unlike a plain box, the fused seam has real concave
/// edges, and it's the natural case for `.between` (JunctionResolver's
/// documented "join A and B, then round the seam" interpretation).
final class JunctionResolutionTests: XCTestCase {
    /// A "chimney": a narrower post overlapping the top of a wider base.
    /// See the identical comment in KernelBridgeTests -- boxes with
    /// matching cross-sections shifted along only one axis fuse into a
    /// plain box with no surviving seam at all, so this mismatched-footprint
    /// fixture is what's needed to exercise concave-edge/section-edge
    /// detection at all.
    private func overlappingBoxes() -> (a: Shape, b: Shape) {
        let a = Shape.box(dx: 10, dy: 10, dz: 10)
        let postPlacement = Matrix4(m: [
            1, 0, 0, 3,
            0, 1, 0, 3,
            0, 0, 1, 8,
            0, 0, 0, 1,
        ])
        let b = try! Shape.box(dx: 4, dy: 4, dz: 10).transformed(by: postPlacement)
        return (a, b)
    }

    func testConvexFilterOnPlainBoxMatchesEveryEdge() throws {
        let box = Shape.box(dx: 10, dy: 20, dz: 30)
        let convex = try JunctionResolver.resolveFilter(.convex, on: box)
        XCTAssertEqual(Set(convex).count, box.edgeCount)
    }

    func testConcaveFilterFindsSeamOnFusedBoxes() throws {
        let (a, b) = overlappingBoxes()
        let (fused, _, _) = try Shape.boolean(.union, target: a, tool: b)
        let concave = try JunctionResolver.resolveFilter(.concave, on: fused)
        XCTAssertFalse(concave.isEmpty, "the reentrant seam of two overlapping fused boxes should have concave edges")
    }

    func testParallelToFindsFourEdgesPerAxisOnABox() throws {
        let box = Shape.box(dx: 10, dy: 20, dz: 30)
        let alongX = try JunctionResolver.resolveFilter(.parallelTo(Vector3(x: 1, y: 0, z: 0)), on: box)
        XCTAssertEqual(alongX.count, 4)
    }

    func testTangentChainFromABoxCornerStaysAtTheSeed() throws {
        // A box's edges meet at 90-degree corners -- nowhere close to
        // tangent-continuous -- so the chain should never grow past the seed.
        let box = Shape.box(dx: 10, dy: 10, dz: 10)
        let seed = try box.nearestEdge(to: Point3(x: 5, y: 0, z: 0))
        let chain = try JunctionResolver.resolveFilter(.tangentChainFrom(seedPoint: Point3(x: 5, y: 0, z: 0)), on: box)
        XCTAssertEqual(chain, [seed])
    }

    func testNearestEdgeIsDeterministic() throws {
        let box = Shape.box(dx: 10, dy: 10, dz: 10)
        let point = Point3(x: 5, y: 0, z: 0)
        let first = try box.nearestEdge(to: point)
        let second = try box.nearestEdge(to: point)
        XCTAssertEqual(first, second)
        XCTAssertLessThan(first, box.edgeCount)
    }

    func testBetweenJunctionFusesAndFilletsTheSeam() async throws {
        let boxA = Node(operation: .box(origin: .zero, size: Vector3(x: 10, y: 10, z: 10), datum: BuiltInDatum.worldXY))
        let boxB = Node(operation: .box(
            origin: Point3(x: 3, y: 3, z: 8),
            size: Vector3(x: 4, y: 4, z: 10),
            datum: BuiltInDatum.worldXY
        ))
        let filletNode = Node(operation: .fillet(junction: .between(boxA.id, boxB.id), radius: 1))

        var document = Document()
        document.add(boxA, addAsRoot: false)
        document.add(boxB, addAsRoot: false)
        document.add(filletNode)

        let evaluator = Evaluator()
        let shape = try await evaluator.evaluate(document, node: filletNode.id)
        let mesh = try shape.tessellated(deflection: 0.1)
        XCTAssertGreaterThan(mesh.vertexCount, 0)
    }

    func testBetweenJunctionOnNonOverlappingBoxesFailsCleanly() async {
        let boxA = Node(operation: .box(origin: .zero, size: Vector3(x: 10, y: 10, z: 10), datum: BuiltInDatum.worldXY))
        let boxB = Node(operation: .box(
            origin: Point3(x: 100, y: 100, z: 100),
            size: Vector3(x: 10, y: 10, z: 10),
            datum: BuiltInDatum.worldXY
        ))
        let filletNode = Node(operation: .fillet(junction: .between(boxA.id, boxB.id), radius: 1))

        var document = Document()
        document.add(boxA, addAsRoot: false)
        document.add(boxB, addAsRoot: false)
        document.add(filletNode)

        let evaluator = Evaluator()
        do {
            _ = try await evaluator.evaluate(document, node: filletNode.id)
            XCTFail("two disjoint boxes have no seam and should fail to resolve")
        } catch {
            // Any EvaluationError is acceptable here -- the load-bearing
            // property is "fails cleanly," matching SS4.4's fallible-
            // transaction discipline, not a specific error case.
        }
    }
}
