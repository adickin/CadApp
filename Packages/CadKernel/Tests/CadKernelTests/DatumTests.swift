import XCTest
@testable import CadKernel

/// ROADMAP.md Phase 4: `Datum.localCoordinates(of:)`/`worldPoint(from:)` are
/// how a screen touch un-projected onto a sketch plane (App layer) becomes
/// a `Point2` for `Sketch.points`, and how solved sketch geometry gets
/// rendered back into 3D -- headless round-trip coverage here.
final class DatumTests: XCTestCase {
    func testWorldXYRoundTrip() {
        let datum = BuiltInDatum.all[BuiltInDatum.worldXY]!
        let local = Point2(x: 12.5, y: -7.25)
        let world = datum.worldPoint(from: local)
        XCTAssertEqual(world.x, 12.5, accuracy: 1e-9)
        XCTAssertEqual(world.y, -7.25, accuracy: 1e-9)
        XCTAssertEqual(world.z, 0, accuracy: 1e-9)

        let roundTripped = datum.localCoordinates(of: world)
        XCTAssertEqual(roundTripped.x, local.x, accuracy: 1e-9)
        XCTAssertEqual(roundTripped.y, local.y, accuracy: 1e-9)
    }

    func testOffsetRotatedDatumRoundTrip() {
        // origin not at zero, axes not world-aligned.
        let datum = Datum(
            origin: Point3(x: 10, y: 20, z: 30),
            xAxis: Vector3(x: 0, y: 1, z: 0),
            yAxis: Vector3(x: 0, y: 0, z: 1)
        )
        let local = Point2(x: 5, y: -3)
        let world = datum.worldPoint(from: local)
        // origin + 5*xAxis + (-3)*yAxis = (10, 25, 27)
        XCTAssertEqual(world.x, 10, accuracy: 1e-9)
        XCTAssertEqual(world.y, 25, accuracy: 1e-9)
        XCTAssertEqual(world.z, 27, accuracy: 1e-9)

        let roundTripped = datum.localCoordinates(of: world)
        XCTAssertEqual(roundTripped.x, local.x, accuracy: 1e-9)
        XCTAssertEqual(roundTripped.y, local.y, accuracy: 1e-9)
    }
}
