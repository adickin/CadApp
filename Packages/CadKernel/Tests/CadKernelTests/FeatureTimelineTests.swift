import XCTest
@testable import CadKernel

/// ROADMAP.md Phase 5: `FeatureTimeline.linearize` is the pure function
/// `AppModel` rebuilds its displayed feature list from after every
/// commit/undo/redo -- these are hand-built `Document` fixtures, no kernel
/// evaluation involved, matching every other pure-document-model test in
/// this file's siblings (DocumentTests, JunctionResolutionTests).
final class FeatureTimelineTests: XCTestCase {
    func testEmptyDocumentLinearizesToEmptyList() {
        XCTAssertEqual(FeatureTimeline.linearize(Document()), [])
    }

    func testLinearChainOfPrimitiveThenFilletThenTransform() {
        let boxID = NodeID()
        let filletID = NodeID()
        let transformID = NodeID()

        var document = Document()
        document.add(Node(id: boxID, operation: .box(origin: .zero, size: Vector3(x: 10, y: 10, z: 10), datum: BuiltInDatum.worldXY)), addAsRoot: false)
        document.add(Node(id: filletID, operation: .fillet(junction: .selection(node: boxID, filter: .all), radius: 1)), addAsRoot: false)
        document.add(Node(id: transformID, operation: .transform(node: filletID, matrix: .identity)))

        let steps = FeatureTimeline.linearize(document)
        XCTAssertEqual(steps.map(\.nodeID), [boxID, filletID, transformID])
    }

    func testBooleanBranchIsNotPartOfTheDisplayedTimeline() {
        // A boolean's `tool` (the staged secondary body being merged in) is
        // a side branch -- once consumed, only the `target` chain shows up
        // in the linear timeline, per the "one staged body, not nested
        // staging" scope decision.
        let bodyID = NodeID()
        let stagedID = NodeID()
        let booleanID = NodeID()

        var document = Document()
        document.add(Node(id: bodyID, operation: .box(origin: .zero, size: Vector3(x: 10, y: 10, z: 10), datum: BuiltInDatum.worldXY)), addAsRoot: false)
        document.add(Node(id: stagedID, operation: .cylinder(base: .zero, axis: Vector3(x: 0, y: 0, z: 1), radius: 2, height: 20)), addAsRoot: false)
        document.add(Node(id: booleanID, operation: .boolean(op: .subtract, target: bodyID, tool: stagedID)))

        let steps = FeatureTimeline.linearize(document)
        XCTAssertEqual(steps.map(\.nodeID), [bodyID, booleanID])
    }

    func testBetweenJunctionWalksItsFirstNode() {
        let aID = NodeID()
        let bID = NodeID()
        let filletID = NodeID()

        var document = Document()
        document.add(Node(id: aID, operation: .box(origin: .zero, size: Vector3(x: 10, y: 10, z: 10), datum: BuiltInDatum.worldXY)), addAsRoot: false)
        document.add(Node(id: bID, operation: .cylinder(base: .zero, axis: Vector3(x: 0, y: 0, z: 1), radius: 2, height: 20)), addAsRoot: false)
        document.add(Node(id: filletID, operation: .fillet(junction: .between(aID, bID), radius: 1)))

        let steps = FeatureTimeline.linearize(document)
        XCTAssertEqual(steps.map(\.nodeID), [aID, filletID])
    }

    func testMissingTipNodeStopsTheWalkWithoutCrashing() {
        // Defensive: a document referencing a root that isn't in `nodes`
        // (shouldn't happen via normal `AppModel` mutation, but this
        // shouldn't infinite-loop or crash if it ever did).
        var document = Document()
        document.roots = [NodeID()]
        XCTAssertEqual(FeatureTimeline.linearize(document), [])
    }
}
