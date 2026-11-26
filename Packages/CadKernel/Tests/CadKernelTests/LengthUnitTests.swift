import XCTest
@testable import CadKernel

/// ROADMAP.md U13 round 3: one length unit for the whole app.
final class LengthUnitTests: XCTestCase {
    func testConvertsAndFormats() {
        XCTAssertEqual(LengthUnit.inches.fromMM(25.4), 1, accuracy: 1e-12)
        XCTAssertEqual(LengthUnit.inches.toMM(2), 50.8, accuracy: 1e-12)
        XCTAssertEqual(LengthUnit.millimetres.format(12.5), "12.5")
        XCTAssertEqual(LengthUnit.millimetres.format(12), "12")
        XCTAssertEqual(LengthUnit.inches.format(25.4), "1")
        XCTAssertEqual(LengthUnit.inches.format(12.7), "0.5")
        XCTAssertEqual(LengthUnit.millimetres.format(-0.01), "0", "no minus zero")
    }

    func testRoundStepsAreRoundInTheirOwnUnit() {
        XCTAssertEqual(GlyphSnap.step(pointsPerMM: 2), 10, "18 pt at 2 pt/mm: 10 mm")
        let inch = GlyphSnap.step(pointsPerMM: 2, unit: .inches)
        XCTAssertEqual(LengthUnit.inches.fromMM(inch), 0.5, accuracy: 1e-12, "half an inch, not 10 mm")
        XCTAssertEqual(LengthUnit.inches.majorStep(forMinor: 25.4), 101.6, accuracy: 1e-9)
    }
}

/// ROADMAP.md U13 round 3 (Adam: "when I draw a cylinder it doesn't look
/// totally round"): the display mesh limits how far a facet turns, and
/// carries the surface's normals for smooth shading.
final class RoundMeshTests: XCTestCase {
    func testASmallCylinderIsMeshedRound() throws {
        // r 5 at the deflection a 150 mm camera gives (0.225 mm): ~11 sides
        // with the distance limit alone.
        let cylinder = try Shape.cylinder(base: .zero, axis: Vector3(x: 0, y: 0, z: 1), radius: 5, height: 20)
        let mesh = try cylinder.copied().tessellated(deflection: 0.225)
        let rim = stride(from: 0, to: mesh.vertexCount, by: 1).filter { i in
            abs(mesh.vertices[i * 3 + 2] - 20) < 1e-4
        }
        let angles = Set(rim.map { i -> Int in
            Int((atan2(Double(mesh.vertices[i * 3 + 1]), Double(mesh.vertices[i * 3])) * 180 / .pi).rounded())
        })
        XCTAssertGreaterThanOrEqual(angles.count, 60, "\(angles.count) points round the rim")
        XCTAssertEqual(mesh.normals.count, mesh.vertices.count, "a normal per vertex")
        // On the side, the normal points straight out from the axis.
        for i in 0..<mesh.vertexCount {
            let x = mesh.vertices[i * 3], y = mesh.vertices[i * 3 + 1], z = mesh.vertices[i * 3 + 2]
            guard z > 1, z < 19 else { continue }
            let nx = mesh.normals[i * 3], ny = mesh.normals[i * 3 + 1], nz = mesh.normals[i * 3 + 2]
            XCTAssertEqual(Double(nx * x + ny * y) / 5, 1, accuracy: 0.01)
            XCTAssertEqual(Double(nz), 0, accuracy: 0.01)
        }
    }
}

/// ROADMAP.md U13 round 3: every tool explains itself on a long press.
final class ToolHelpTests: XCTestCase {
    func testEveryToolHasHelp() {
        for tool in ToolID.allCases {
            let help = ToolHelp.entry(for: tool)
            XCTAssertGreaterThan(help.summary.count, 10, "\(tool)")
            XCTAssertFalse(help.steps.isEmpty, "\(tool)")
        }
    }
}
