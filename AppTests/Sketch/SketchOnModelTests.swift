import XCTest
import CadKernel
@testable import CadApp

/// Sketches on a body's face, and what they build: extrude (join, cut, new
/// body, through), re-extrude, reopen. Finger Only; the default Home view.
@MainActor
final class SketchOnModelTests: XCTestCase {
    private var app: AppHarness!
    private var c: CGPoint { app.centre }
    private func at(_ dx: CGFloat, _ dy: CGFloat) -> CGPoint { CGPoint(x: c.x + dx, y: c.y + dy) }
    private let boxTop = Point3(x: 20, y: 15, z: 20)

    override func setUp() async throws {
        app = try await launchApp(preset: .fingerOnly)
    }

    private func draw(_ tool: ToolID?, _ a: CGPoint, _ b: CGPoint) async throws {
        if let tool { try await app.use(tool) }
        let drew = try await app.drag(from: a, to: b)
        XCTAssertTrue(drew, "the stroke drew")
    }

    /// Box; a sketch on its top face (a selected flat face opens one straight away).
    private func sketchOnTheBoxTop() async throws {
        try await app.addBox()
        try await app.tap(app.screen(boxTop)) // the box was selected whole; this picks its top face
        try await app.use(.sketch)
        XCTAssertTrue(app.model.activeSketchIsPresent, "a selected flat face is sketched on straight away")
    }

    /// Box, then a circle on its top face extruded 10 as a New Body: Body 2,
    /// a cylinder whose top is at z = 30.
    private func boxWithACylinderBodyOnTop() async throws {
        try await sketchOnTheBoxTop()
        let middle = app.screen(boxTop)
        try await draw(.circle, middle, CGPoint(x: middle.x + 45, y: middle.y))
        try await app.tap(CGPoint(x: middle.x - 15, y: middle.y + 10)) // inside the circle: its region
        XCTAssertNotNil(app.model.selectedRegion)
        app.model.extrudeResult = .newBody // Auto would join it to the box (U5)
        app.model.extrudeSelectedRegion()
        try await app.settle()
        XCTAssertEqual(app.bodyNames, ["Body 1", "Body 2"], "the extrusion is a body of its own")
    }

    private var cylinderTop: CGPoint { app.screen(20, 15, 30) }

    /// Line is armed when a sketch on a face opens: a drag draws.
    func testSketchOnAFaceWithLineArmed() async throws {
        try await sketchOnTheBoxTop()
        try await draw(nil, at(-40, 0), at(40, 0))
        XCTAssertFalse(app.dimensionTexts.isEmpty, "Line is armed when a sketch opens")
    }

    /// ROADMAP.md Phase 6l: "if I extrude a face I can't select an extruded
    /// face and then draw on top of it" -- with the extrusion's arrow still up.
    func testCanSketchOnTopOfAnExtrudedBody() async throws {
        try await boxWithACylinderBodyOnTop()
        XCTAssertNotNil(app.model.selectedExtrudeID, "extruding selects the extrusion (its arrow)")
        try await app.tap(cylinderTop)
        XCTAssertNil(app.model.selectedExtrudeID, "a canvas tap puts the arrow away")
        XCTAssertEqual(app.selected, "Face of Body 2", "the extruded body's top face is selectable")
        try await app.use(.sketch)
        XCTAssertTrue(app.model.activeSketchIsPresent, "a sketch opens on the new face")
    }

    /// Join on the second body's face joins *that* body (Phase 6l).
    func testJoinOnTheSecondBodyJoinsThatBody() async throws {
        try await boxWithACylinderBodyOnTop()
        try await app.tap(cylinderTop)
        try await app.use(.sketch)
        let top = cylinderTop
        try await draw(.circle, top, CGPoint(x: top.x + 35, y: top.y))
        try await app.tap(CGPoint(x: top.x - 20, y: top.y)) // inside, clear of its centre point and outline
        XCTAssertEqual(app.model.extrudeResult, .newBody, "the last extrude's choice carries over")
        app.model.extrudeResult = .join
        app.model.extrudeSelectedRegion()
        try await app.settle()
        XCTAssertEqual(app.bodyNames, ["Body 1", "Body 2"], "nothing left as a body of its own")
        XCTAssertEqual(app.history.filter { $0 == "Boolean union" }.count, 1)
    }

    /// A circle on the box's top face, dragged out by its arrow, joins the
    /// box; dragged in instead, cuts it (Auto). Its only region extruded, the
    /// sketch closes.
    func testDraggingARegionOutJoinsAndInCuts() async throws {
        for (distance, expect) in [(10.0, "Boolean union"), (-10.0, "Boolean subtract")] {
            app = try await launchApp(preset: .fingerOnly)
            try await sketchOnTheBoxTop()
            let middle = app.screen(boxTop)
            try await draw(.circle, middle, CGPoint(x: middle.x + 45, y: middle.y))
            try await app.tap(CGPoint(x: middle.x - 15, y: middle.y + 10))
            XCTAssertNotNil(app.model.dragHandle(.regionExtrude), "a selected region shows the extrude arrow")
            app.model.beginDragHandle(.regionExtrude)
            app.model.updateDragHandle(.regionExtrude, value: distance)
            app.model.endDragHandle(.regionExtrude)
            try await app.settle()
            XCTAssertFalse(app.model.activeSketchIsPresent, "its only region extruded, the sketch closes")
            XCTAssertEqual(app.bodyNames, ["Body 1"], "\(expect): merged into Body 1")
            XCTAssertEqual(app.history.last, expect)
        }
    }

    /// Projecting a box's edges into a sketch on its top face: fixed
    /// construction geometry.
    func testProjectEdges() async throws {
        try await app.addBox()
        try await app.clear()
        try await app.doubleTap(app.screen(boxTop)) // look straight at the top face
        try await app.use(.sketch)
        XCTAssertTrue(app.model.activeSketchIsPresent)
        try await app.use(.project)
        XCTAssertGreaterThanOrEqual(app.constraintTitles.filter { $0 == "Fixed" }.count, 4, "projected corners are fixed")
    }

    // MARK: On a cylinder's top, seen from above (Adam's text-on-a-cylinder flow)

    /// The default cylinder (⌀10 h20 at the origin), its top face picked, a
    /// sketch opened on it, the camera Top.
    private func sketchOnTheCylinderTopFromAbove() async throws {
        try await app.use(.cylinder)
        try await app.done()
        try await app.tap(app.screen(0, 0, 20))
        XCTAssertEqual(app.selected, "Face of Body 1", "the top face")
        try await app.use(.sketch)
        XCTAssertTrue(app.model.activeSketchIsPresent)
        app.model.showStandardView(.top)
        try await app.settle()
    }

    /// Tap with Text armed, then the letters: Extrude makes one body of every
    /// letter, the sketch closes (round 3), and the distance is there to change.
    func testExtrudeTextThenChangeItsDistance() async throws {
        app = try await launchApp(preset: .fingerOnly)
        try await app.sketchOnGround()
        try await app.use(.text)
        try await app.tap(c)
        app.model.updateSelectedText { $0.string = "CAD" }
        try await app.tap(at(250, 60))
        try await app.tap(at(0, -10))
        XCTAssertNotNil(app.model.selectedText)
        app.model.extrudeSelectedRegion()
        try await app.settle()
        XCTAssertFalse(app.model.activeSketchIsPresent, "the sketch closed")
        XCTAssertNotNil(app.model.dragHandle(.extrudeEdit), "the extrusion's arrow")
        app.model.applyExtrudeDistance(4)
        try await app.settle()
        XCTAssertEqual(app.history, ["Extrude face, 4.0"], "the distance changed")
        XCTAssertEqual(app.bodyNames, ["Body 1"], "one body for the whole word")
        XCTAssertEqual(app.failures, [])
    }

    /// Adam: "a cylinder, a rectangle centred on top, text above it -- how do
    /// I cut the rectangle as a hole through it?" Cut Through, one tap.
    func testCutARectangleThroughACylinderWithTextBeside() async throws {
        try await sketchOnTheCylinderTopFromAbove()
        try await draw(.rectangle, at(-70, -25), at(70, 25))
        try await app.use(.text)
        try await app.tap(at(0, 75))
        try await app.tap(app.emptySpot())
        try await app.tap(at(35, -10)) // inside the rectangle, clear of its glyphs
        XCTAssertEqual(app.selected, "1 shape")
        app.model.cutThroughSelectedRegion()
        try await app.settle()
        XCTAssertTrue(app.model.activeSketchIsPresent, "the text is still to do: the sketch stays open")
        XCTAssertNil(app.model.dragHandle(.extrudeEdit), "a through cut has no depth to drag")
        XCTAssertTrue(app.history.contains("Boolean subtract"), "cut from the cylinder")
        XCTAssertEqual(app.bodyNames, ["Body 1"], "the cutter isn't a body of its own")
        XCTAssertEqual(app.failures, [])
    }

    /// Adam: "If I extrude text then click the text in the sketch again and
    /// extrude it, it extrudes twice." Extruding it again changes its extrusion.
    func testExtrudingTextAgainChangesItsExtrusion() async throws {
        try await sketchOnTheCylinderTopFromAbove()
        try await draw(.rectangle, at(-70, -25), at(70, 25)) // keeps the sketch open after the text goes
        try await app.use(.text)
        try await app.tap(at(0, 75))
        try await app.tap(app.emptySpot())
        try await app.tap(at(0, 65)) // the letters
        XCTAssertNotNil(app.model.selectedText)
        XCTAssertFalse(app.model.selectedRegionIsBuilt, "not built yet")
        app.model.extrudeSelectedRegion()
        try await app.settle()
        XCTAssertTrue(app.model.activeSketchIsPresent, "the rectangle is still to do")
        try await app.tap(app.emptySpot())
        try await app.tap(at(0, 65))
        XCTAssertNotNil(app.model.selectedText, "the text is selected again")
        XCTAssertTrue(app.model.selectedRegionIsBuilt, "it's built: the button changes it")
        app.model.extrudeSelectedRegion()
        try await app.settle()
        XCTAssertEqual(app.history.filter { $0 == "Boolean union" }.count, 1, "one join, not two")
        XCTAssertEqual(app.failures, [])
    }

    /// Adam: "add a body, add a text on top and extrude it, finish the
    /// sketch, go into the Outliner and try to reopen the sketch -- I can't."
    func testReopenATextSketchOnAFace() async throws {
        try await sketchOnTheCylinderTopFromAbove()
        try await app.use(.text)
        try await app.tap(at(0, 75))
        try await app.tap(app.emptySpot())
        try await app.tap(at(0, 65))
        app.model.extrudeSelectedRegion()
        try await app.settle()
        if app.model.activeSketchIsPresent { app.model.finishSketch(); try await app.settle() }
        XCTAssertFalse(app.model.activeSketchIsPresent, "the sketch is closed")
        let row = try XCTUnwrap(app.model.sketchRows.first, "the sketch is listed")
        if let step = row.usedBy { app.model.editSketchFeature(step) } else { app.model.editProfile(row.id) }
        try await app.settle()
        XCTAssertTrue(app.model.activeSketchIsPresent, "the sketch is open again")
        XCTAssertTrue(app.model.isEditingExistingSketch, "its ✓ is Update")
    }
}
