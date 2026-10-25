import XCTest
@testable import CadKernel

/// ROADMAP.md Phase U8 item 5: Move arrow drags snap to other bodies'
/// vertices and midpoints, then to grid steps.
final class MoveSnapTests: XCTestCase {
    // A 10mm cube at x 0...10.
    private let lo = Point3(x: 0, y: 0, z: 0), hi = Point3(x: 10, y: 10, z: 10)

    func testFarSideLinesUpWithATarget() {
        let r = MoveSnap.snap(raw: 19.4, axis: 0, min: lo, max: hi, targets: [Point3(x: 30, y: 2, z: 2)],
                              threshold: 1, gridStep: nil)
        XCTAssertEqual(r.delta, 20, accuracy: 1e-12)
        XCTAssertEqual(r.target, Point3(x: 30, y: 2, z: 2))
        XCTAssertEqual(r.reference, 2)
    }

    func testNearestOfSidesAndMiddleWins() {
        // Target at x = 24: the middle (5) needs 19, the near side 24, the far side 14.
        let r = MoveSnap.snap(raw: 18.6, axis: 0, min: lo, max: hi, targets: [Point3(x: 24, y: 0, z: 0)],
                              threshold: 1, gridStep: 10)
        XCTAssertEqual(r.delta, 19, accuracy: 1e-12)
        XCTAssertEqual(r.reference, 1)
    }

    func testOnlyTheDragAxisCounts() {
        let r = MoveSnap.snap(raw: 3, axis: 1, min: lo, max: hi, targets: [Point3(x: 3, y: 50, z: 3)],
                              threshold: 1, gridStep: nil)
        XCTAssertEqual(r.delta, 3)
        XCTAssertNil(r.target)
    }

    func testGridStepWhenNoTargetIsNear() {
        let r = MoveSnap.snap(raw: 8.6, axis: 2, min: Point3(x: 0, y: 0, z: 2), max: hi, targets: [],
                              threshold: 1, gridStep: 5)
        XCTAssertEqual(r.delta, 8, accuracy: 1e-12, "the near side (z 2) lands on 10")
        XCTAssertNil(r.target)
        XCTAssertEqual(r.reference, 0)
    }

    func testTargetsBeatTheGrid() {
        let r = MoveSnap.snap(raw: 10.2, axis: 0, min: lo, max: hi, targets: [Point3(x: 20.7, y: 0, z: 0)],
                              threshold: 1, gridStep: 10)
        XCTAssertEqual(r.delta, 10.7, accuracy: 1e-12)
    }

    func testNothingInRangeLeavesTheDragAlone() {
        let r = MoveSnap.snap(raw: 13.3, axis: 0, min: lo, max: hi, targets: [Point3(x: 50, y: 0, z: 0)],
                              threshold: 0.5, gridStep: 10)
        XCTAssertEqual(r, MoveSnap.Result(delta: 13.3, target: nil, reference: nil))
    }
}
