import XCTest
@testable import CadKernel

/// ROADMAP.md Phase U9 item 4: projecting edges onto a sketch plane.
final class SketchProjectionTests: XCTestCase {
    private let top = BuiltInDatum.all[BuiltInDatum.worldXY]!

    func testABoxsEdgesOnATopSketch() {
        // Bottom and top squares plus four verticals.
        func square(_ z: Double) -> [[Point3]] {
            let c = [Point3(x: 0, y: 0, z: z), Point3(x: 10, y: 0, z: z), Point3(x: 10, y: 10, z: z), Point3(x: 0, y: 10, z: z)]
            return (0..<4).map { [c[$0], c[($0 + 1) % 4]] }
        }
        let verticals = [(0.0, 0.0), (10, 0), (10, 10), (0, 10)].map { [Point3(x: $0.0, y: $0.1, z: 0), Point3(x: $0.0, y: $0.1, z: 5)] }
        let projected = SketchProjection.project(square(0) + square(5) + verticals, onto: top)
        XCTAssertEqual(projected.count, 4, "top and bottom coincide; verticals are seen end-on")
        for curve in projected { guard case .line = curve else { return XCTFail("\(curve)") } }
    }

    func testACircleIsRecognised() {
        let ring = (0...32).map { i -> Point3 in
            let t = Double(i) / 32 * 2 * .pi
            return Point3(x: 5 + 3 * cos(t), y: 2 + 3 * sin(t), z: 7)
        }
        let projected = SketchProjection.project([ring], onto: top)
        guard case .circle(let c, let r)? = projected.first, projected.count == 1 else { return XCTFail("\(projected)") }
        XCTAssertEqual(c.x, 5, accuracy: 1e-9)
        XCTAssertEqual(r, 3, accuracy: 1e-9)
    }

    func testAnArc() {
        let quarter = (0...8).map { i -> Point3 in
            let t = Double(i) / 8 * .pi / 2
            return Point3(x: 4 * cos(t), y: 4 * sin(t), z: 0)
        }
        guard case .arc(_, let r, let s, let e)? = SketchProjection.project([quarter], onto: top).first else { return XCTFail() }
        XCTAssertEqual(r, 4, accuracy: 1e-9)
        XCTAssertEqual(s, 0, accuracy: 1e-9)
        XCTAssertEqual(e, .pi / 2, accuracy: 1e-9)
    }

    func testAClockwiseArcIsStoredAnticlockwise() {
        let quarter = (0...8).map { i -> Point3 in
            let t = .pi / 2 - Double(i) / 8 * .pi / 2
            return Point3(x: 4 * cos(t), y: 4 * sin(t), z: 0)
        }
        guard case .arc(_, _, let s, let e)? = SketchProjection.project([quarter], onto: top).first else { return XCTFail() }
        XCTAssertEqual(s, 0, accuracy: 1e-9)
        XCTAssertEqual(e, .pi / 2, accuracy: 1e-9)
    }

    func testACircleSeenSidewaysIsALine() {
        // A circle in the XZ plane, projected on XY: a 6mm line.
        let ring = (0...32).map { i -> Point3 in
            let t = Double(i) / 32 * 2 * .pi
            return Point3(x: 3 * cos(t), y: 0, z: 3 * sin(t))
        }
        let projected = SketchProjection.project([ring], onto: top)
        XCTAssertFalse(projected.isEmpty)
        for curve in projected { guard case .line = curve else { return XCTFail("\(curve)") } }
    }
}
