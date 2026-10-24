import XCTest
@testable import CadKernel

/// ROADMAP.md Phase U2: view-control math and construction planes.
final class ViewMathTests: XCTestCase {
    func testStandardViewsLookFromTheRightSide() {
        func eye(_ v: StandardView) -> Vector3 {
            let a = v.angles
            return ViewMath.eyeDirection(azimuth: a.azimuth, elevation: a.elevation)
        }
        XCTAssertGreaterThan(eye(.top).z, 0.999, "top looks down from +Z")
        XCTAssertEqual(eye(.front).y, -1, accuracy: 1e-9, "front looks from -Y")
        XCTAssertEqual(eye(.right).x, 1, accuracy: 1e-9, "right looks from +X")
        let iso = eye(.iso)
        XCTAssertEqual(iso.x, -iso.y, accuracy: 1e-9)
        XCTAssertEqual(iso.x, iso.z, accuracy: 1e-9, "iso: equal parts of all three axes")
        XCTAssertEqual(iso.magnitude, 1, accuracy: 1e-9)
    }

    func testFitDistanceUsesTheNarrowerSide() {
        let fov = Double.pi / 4
        let wide = ViewMath.fitDistance(radius: 10, fovY: fov, aspect: 2, margin: 1)
        XCTAssertEqual(wide, 10 / sin(fov / 2), accuracy: 1e-9, "landscape: height limits")
        let tall = ViewMath.fitDistance(radius: 10, fovY: fov, aspect: 0.5, margin: 1)
        XCTAssertGreaterThan(tall, wide, "portrait: width limits, so further back")
    }

    func testBoundingSphere() {
        let s = ViewMath.boundingSphere(min: .zero, max: Point3(x: 2, y: 2, z: 1))
        XCTAssertEqual(s.center, Point3(x: 1, y: 1, z: 0.5))
        XCTAssertEqual(s.radius, 1.5, accuracy: 1e-9)
    }

    func testShortestAngleGoesTheShortWayRound() {
        XCTAssertEqual(ViewMath.shortestAngleDelta(from: 0.1, to: 2 * .pi - 0.1), -0.2, accuracy: 1e-9)
        XCTAssertEqual(ViewMath.shortestAngleDelta(from: -3, to: 3), 6 - 2 * .pi, accuracy: 1e-9)
        XCTAssertEqual(ViewMath.shortestAngleDelta(from: 1, to: 1), 0, accuracy: 1e-12)
    }

    func testTopDownAzimuthPutsXOnTheRight() {
        XCTAssertEqual(ViewMath.azimuth(puttingOnScreenRight: Vector3(x: 1, y: 0, z: 0)), StandardView.top.angles.azimuth, accuracy: 1e-9,
                       "the Top standard view already has X to the right")
        // Screen right for a camera looking down at azimuth az is (-sin az, cos az).
        let az = ViewMath.azimuth(puttingOnScreenRight: Vector3(x: 0, y: 1, z: 0))
        XCTAssertEqual(-sin(az), 0, accuracy: 1e-9)
        XCTAssertEqual(cos(az), 1, accuracy: 1e-9)
    }

    func testLookingAtAFace() {
        let side = ViewMath.anglesLooking(along: Vector3(x: 0, y: 1, z: 0), currentAzimuth: 0)
        XCTAssertEqual(side.azimuth, .pi / 2, accuracy: 1e-9)
        XCTAssertEqual(side.elevation, 0, accuracy: 1e-9)
        let top = ViewMath.anglesLooking(along: Vector3(x: 0, y: 0, z: 1), currentAzimuth: 0.7)
        XCTAssertEqual(top.azimuth, 0.7, "straight up keeps the azimuth")
        XCTAssertEqual(top.elevation, ViewMath.maxElevation, accuracy: 1e-9)
    }
}

final class PlaneTests: XCTestCase {
    func testAddNameAndRemoveAPlane() throws {
        var doc = Document()
        let xy = try XCTUnwrap(doc.datums[BuiltInDatum.worldXY])
        let id = doc.addPlane(xy.offsetAlongNormal(by: 10))
        XCTAssertEqual(doc.userPlanes, [id])
        XCTAssertEqual(doc.planeName(id), "Plane 1")
        XCTAssertEqual(doc.planeName(BuiltInDatum.worldXZ), "Front (XZ)")
        XCTAssertEqual(doc.datums[id]?.origin.z ?? 0, 10, accuracy: 1e-9)
        doc.renamePlane(id, to: "Lid")
        XCTAssertEqual(doc.planeName(id), "Lid")
        XCTAssertTrue(doc.removePlane(id))
        XCTAssertNil(doc.datums[id])
        XCTAssertFalse(doc.removePlane(BuiltInDatum.worldXY), "built-in planes stay")
    }

    func testAPlaneWithASketchOnItCantBeRemoved() async throws {
        var doc = Document()
        let xy = try XCTUnwrap(doc.datums[BuiltInDatum.worldXY])
        let plane = doc.addPlane(xy.offsetAlongNormal(by: 5))
        var sketch = Sketch(plane: .datum(plane))
        SketchConstructionHelpers.rectangle(in: &sketch, corner: .zero, width: 4, height: 4)
        let sketchID = SketchID()
        doc.setSketch(sketch, id: sketchID)
        let body = doc.addBody(.extrude(sketch: sketchID, region: nil, distance: 2, direction: .positive))
        XCTAssertFalse(doc.removePlane(plane))
        let result = await Evaluator().evaluate(doc)
        let box = try XCTUnwrap(result.shape(for: body)).boundingBox()
        XCTAssertEqual(box.min.z, 5, accuracy: 1e-6, "the extrude sits on the offset plane")
        XCTAssertEqual(box.max.z, 7, accuracy: 1e-6)
    }

    func testPlanesSurviveJSON() throws {
        var doc = Document()
        let id = doc.addPlane(Datum(origin: Point3(x: 1, y: 2, z: 3), normal: Vector3(x: 0, y: 1, z: 0)))
        let decoded = try JSONDecoder().decode(Document.self, from: JSONEncoder().encode(doc))
        XCTAssertEqual(decoded.userPlanes, [id])
        XCTAssertEqual(decoded.planeName(id), "Plane 1")
    }
}
