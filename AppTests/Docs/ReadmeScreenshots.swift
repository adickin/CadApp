import XCTest
import CadKernel
@testable import CadApp

/// The README's pictures, made by driving the real app (not mock-ups), so
/// they can be made again when the app changes. Skipped in a normal run;
/// `scripts/readme-screenshots.sh` runs them on an iPhone and an iPad and
/// puts the pictures in `docs/images/`.
@MainActor
final class ReadmeScreenshots: XCTestCase {
    private var app: AppHarness!

    override func setUp() async throws {
        guard ProcessInfo.processInfo.environment["README_SHOTS"] != nil else {
            throw XCTSkip("README pictures: run scripts/readme-screenshots.sh")
        }
    }

    override func tearDown() async throws {
        app?.close()
        app = nil
        UserDefaults.standard.removeObject(forKey: "sidebarOpen")
    }

    private var device: String { UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "iphone" }

    private func shot(_ name: String) async throws {
        try await app.settle()
        try await app.pause()
        app.screenshot("\(device)-\(name)")
    }

    private func launch(sidebar: Bool = false) async throws {
        UserDefaults.standard.set(sidebar, forKey: "sidebarOpen")
        app = try await AppHarness.launch(preset: .fingerOnly)
    }

    /// Box; a sketch on its top face; a rectangle across it.
    private func grooveSketch() async throws {
        try await app.addBox()
        try await app.tap(app.screen(20, 15, 20)) // the top face
        try await app.use(.sketch)
        try await app.use(.rectangle)
        _ = try await app.drag(from: app.screen(12, 4, 20), to: app.screen(28, 26, 20))
    }

    /// Taps a rectangle's end -- wherever it is now (Collinear slides the
    /// rectangle) -- then the face's edge.
    private func selectEnd(nearY y: Double, edge: Double) async throws {
        guard let sketch = app.model.activeSketch, let datum = app.model.activeSketchTrueDatum,
              let solved = app.model.solvedSketch else { return XCTFail("no sketch") }
        let ends = sketch.entities.compactMap { id, entity -> (Point3, Point3)? in
            guard case .line(let a, let b) = entity, !sketch.construction.contains(id),
                  !sketch.projections.contains(where: { $0.entities.contains(id) }),
                  let pa = solved.points[a].map(datum.worldPoint(from:)),
                  let pb = solved.points[b].map(datum.worldPoint(from:)), abs(pa.y - pb.y) < 0.01 else { return nil }
            return (pa, pb)
        }
        let (a, b) = try XCTUnwrap(ends.min { abs($0.0.y - y) < abs($1.0.y - y) })
        try await app.tap(app.screen((a.x + b.x) / 2, a.y, 20))
        try await app.tap(app.screen(4, edge, 20))
    }

    /// The sketch: a rectangle's end and the face's edge picked, the Smart
    /// menu offering Collinear.
    func testSketchOnAFace() async throws {
        try await launch()
        try await grooveSketch()
        try await selectEnd(nearY: 4, edge: 0)
        try await shot("sketch")
    }

    /// The part: a groove cut across the box, ends on its edges, and two
    /// counterbored holes; the Outliner open.
    func testAPart() async throws {
        try await launch(sidebar: true)
        try await grooveSketch()
        for (y, edge) in [(4.0, 0.0), (26.0, 30.0)] {
            try await selectEnd(nearY: y, edge: edge)
            XCTAssertTrue(app.offered.contains(.collinear), "the end and the edge: \(app.selected ?? "")")
            app.model.invokeSketchTool(.collinear)
            try await app.settle()
            try await app.clear()
        }
        try await app.tap(app.screen(20, 15, 20)) // inside the rectangle
        XCTAssertNotNil(app.model.selectedRegion)
        app.model.extrudeResult = .cut // 8 deep: a groove, not two halves
        app.model.extrudeDistance = 8
        app.model.extrudeSelectedRegion()
        try await app.settle()
        if app.model.activeSketchIsPresent { app.model.finishSketch() }
        for x in [6.0, 34.0] {
            try await app.clear()
            try await app.tap(app.screen(x, 15, 20))
            try await app.use(.hole)
            app.model.pickHoleHead(.counterbore)
            try await app.done()
        }
        try await app.clear()
        XCTAssertEqual(app.failures, [])
        print("README part history:", app.history)
        app.model.goHome()
        try await shot("part")
    }

    /// Hole, its panel open: size, head, depth.
    func testTheHoleTool() async throws {
        try await launch()
        try await app.addBox()
        try await app.clear()
        try await app.tap(app.screen(12, 10, 20))
        try await app.use(.hole)
        app.model.pickHoleHead(.countersink)
        try await shot("hole")
    }

    /// Move: the gizmo's arrows and rings.
    func testMove() async throws {
        try await launch()
        try await app.addBox()
        try await app.use(.move)
        try await shot("move")
    }

    /// Measure: a body's volume and mass.
    func testMeasure() async throws {
        try await launch()
        app.model.material = .pla
        try await app.addBox()
        try await app.use(.fillet)
        app.model.setDragHandleValue(.filletRadius, 3)
        try await app.done()
        try await app.tap(app.screen(20, 15, 20))
        try await app.use(.selectBody)
        try await app.use(.measure)
        try await shot("measure")
    }
}
