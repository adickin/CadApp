import XCTest
import CadKernel
@testable import CadApp

/// Sketching on the ground, seen from straight above (screen directions are
/// the plane's), Finger Only -- the old UI tests' `sketchOnGrid`. Strokes and
/// taps go through `MetalView.Coordinator`'s raw-touch path as a finger's do;
/// places are screen offsets from the canvas centre, as they were.
@MainActor
final class SketchTests: XCTestCase {
    private var app: AppHarness!
    private var c: CGPoint { app.centre }

    override func setUp() async throws {
        app = try await launchApp(preset: .fingerOnly)
        try await app.sketchOnGround()
        XCTAssertTrue(app.model.activeSketchIsPresent)
    }

    private func at(_ dx: CGFloat, _ dy: CGFloat) -> CGPoint { CGPoint(x: c.x + dx, y: c.y + dy) }

    private func draw(_ tool: ToolID?, _ a: CGPoint, _ b: CGPoint) async throws {
        if let tool { try await app.use(tool) }
        let drew = try await app.drag(from: a, to: b)
        XCTAssertTrue(drew, "the stroke drew")
    }

    /// A tap well clear of everything: clears the sketch selection.
    private func tapClear() async throws { try await app.tap(at(250, 60)) }

    // MARK: Drawing (ROADMAP.md Phase U4, U9)

    /// Line is armed when a sketch opens: a drag draws.
    func testLineIsArmedWhenASketchOpens() async throws {
        try await draw(nil, at(-40, 0), at(40, 0))
        XCTAssertEqual(app.lengthLabels.count, 1)
    }

    /// Three-point arc: a stroke for the ends, then a touch for the bulge.
    func testThreePointArc() async throws {
        try await draw(.arc, at(-60, 0), at(60, 0))
        XCTAssertNotNil(app.model.pendingArc, "waiting for the third point")
        XCTAssertTrue(app.dimensionTexts.isEmpty, "nothing committed yet")
        try await app.tap(at(0, -60))
        XCTAssertNil(app.model.pendingArc)
        XCTAssertTrue(app.dimensionTexts.contains { $0.hasPrefix("R") }, "the arc carries a radius label")
    }

    /// A polygon is a closed region straight away.
    func testPolygonMakesARegion() async throws {
        try await draw(.polygon, at(0, 0), at(70, 0))
        try await app.tap(at(35, -20)) // between two construction spokes
        XCTAssertNotNil(app.model.selectedRegion, "the hexagon is one region")
        XCTAssertNotNil(app.model.dragHandle(.regionExtrude), "with its extrude arrow")
    }

    /// The Point tool places a point (selected, so Delete would remove it).
    func testPointTool() async throws {
        try await app.use(.point)
        try await app.tap(at(30, 30))
        XCTAssertEqual(app.selected, "1 point")
    }

    /// Trim: a horizontal line crossed by a vertical one; trimming its left
    /// end leaves the right part only.
    func testTrimAnEnd() async throws {
        try await draw(nil, at(-120, 40), at(120, 40))
        try await draw(.line, at(0, -40), at(0, 120))
        let before = app.lengthLabels.max() ?? 0
        try await app.use(.trim)
        try await app.tap(at(-90, 40))
        XCTAssertEqual(app.lengthLabels.count, 2, "still two lines")
        XCTAssertLessThan(app.lengthLabels.max() ?? 0, before, "the long line got shorter")
    }

    /// Extend: a short line grows to the vertical one it points at.
    func testExtendALine() async throws {
        try await draw(nil, at(-140, 40), at(-60, 40))
        try await draw(.line, at(0, -40), at(0, 120))
        let before = app.lengthLabels.reduce(0, +)
        try await app.use(.extend)
        try await app.tap(at(-66, 40))
        XCTAssertEqual(app.lengthLabels.count, 2)
        XCTAssertGreaterThan(app.lengthLabels.reduce(0, +), before + 1, "the short line got longer")
    }

    /// Offset a circle from the Smart menu: a second, bigger circle.
    func testOffsetACircle() async throws {
        try await draw(.circle, at(0, 0), at(60, 0))
        try await app.tap(at(0, -60)) // on the circle
        XCTAssertEqual(app.selected, "1 circle")
        try await app.use(.offset)
        XCTAssertEqual(app.dimensionTexts.filter { $0.hasPrefix("R") }.count, 2)
    }

    // MARK: Constraints and dimensions

    /// A horizontal line's constraint is listed, can be turned off, deleted.
    func testConstraintsList() async throws {
        try await draw(nil, at(-80, 40), at(80, 40))
        XCTAssertEqual(app.constraintTitles, ["Horizontal"])
        let row = app.model.constraintRows[0]
        app.model.toggleSuppressed(row.id)
        XCTAssertEqual(app.model.constraintRows.first?.suppressed, true)
        app.model.deleteConstraint(row.id)
        XCTAssertEqual(app.constraintTitles, [])
    }

    /// HANDOFF 6.6.2: a rectangle's top set to 50, then its bottom to 60, is
    /// refused -- and says what it fought (the 50), shown red until an edit
    /// goes through. How much is still free is shown too.
    func testAConflictNamesWhatItFights() async throws {
        try await draw(.rectangle, at(-80, -40), at(80, 40))
        XCTAssertEqual(app.model.sketchFreedom, "4 free to move", "where it is (2) and how big (2)")
        try await app.tap(at(-40, -40)) // the top side
        app.model.dimensionValue = 50
        app.model.commitDimension()
        try await app.settle()
        let fifty = try XCTUnwrap(app.model.constraintRows.first { $0.title == "Distance 50.0" }?.id)
        try await tapClear()
        try await app.tap(at(-40, 40)) // the bottom side
        app.model.dimensionValue = 60
        app.model.commitDimension()
        try await app.settle()
        let message = try XCTUnwrap(app.model.sketchErrorMessage)
        XCTAssertTrue(message.contains("Distance 50.0"), "it names the 50: \(message)")
        XCTAssertTrue(app.model.conflictingConstraints.contains(fifty))
        app.model.dimensionValue = 50 // agrees with the top
        app.model.commitDimension()
        try await app.settle()
        XCTAssertEqual(app.model.conflictingConstraints, [], "an edit that goes through clears it")
        XCTAssertNil(app.model.sketchErrorMessage)
    }

    /// A horizontal line's glyph selects its constraint, and Delete takes it off.
    func testAGlyphSelectsItsConstraint() async throws {
        try await draw(nil, at(-80, 40), at(80, 40))
        let glyphs = app.model.sketchGlyphs.compactMap(\.constraint)
        let first = try XCTUnwrap(glyphs.first, "an inferred constraint shows a glyph once committed")
        app.model.selectConstraint(first)
        XCTAssertEqual(app.selected, "1 constraint")
        try await app.use(.deleteSketchItems)
        XCTAssertEqual(app.model.sketchGlyphs.compactMap(\.constraint).count, glyphs.count - 1)
    }

    /// A line picked by a tap shows its length and suggests constraints; the
    /// length sets; an empty tap clears.
    func testALineShowsItsLength() async throws {
        try await draw(.rectangle, at(-60, -40), at(60, 40))
        XCTAssertNil(app.model.dimensionTarget, "nothing selected: no dimension")
        try await app.tap(at(-30, -40)) // the top side, clear of its label
        XCTAssertEqual(app.selected, "1 line")
        XCTAssertEqual(app.model.dimensionTitle, "Length")
        XCTAssertTrue(app.offered.contains(.horizontal) || app.offered.contains(.vertical) || app.offered.contains(.equal),
                      "the Smart menu suggests constraints for it: \(app.offered)")
        app.model.dimensionValue = 75
        app.model.commitDimension()
        try await app.settle()
        XCTAssertEqual(app.model.dimensionValue, 75)
        XCTAssertTrue(app.lengthLabels.contains(75))
        try await tapClear()
        XCTAssertNil(app.model.dimensionTarget)
    }

    /// Two lines that aren't parallel: the dimension is the angle between them.
    func testTwoLinesGiveAnAngle() async throws {
        let a1 = at(-150, 60), a2 = at(-30, 60), b1 = at(30, 60), b2 = at(90, -40)
        try await draw(nil, a1, a2)
        try await draw(.line, b1, b2)
        // A quarter of the way along each -- clear of the label at its middle.
        try await app.tap(CGPoint(x: a1.x + (a2.x - a1.x) / 4, y: a1.y + (a2.y - a1.y) / 4))
        try await app.tap(CGPoint(x: b1.x + (b2.x - b1.x) / 4, y: b1.y + (b2.y - b1.y) / 4))
        XCTAssertEqual(app.selected, "2 lines")
        XCTAssertEqual(app.model.dimensionTitle, "Angle", "two non-parallel lines give an angle")
        app.model.dimensionValue = 60
        app.model.commitDimension()
        try await app.settle()
        XCTAssertTrue(app.dimensionTexts.contains("60.0°"), "the angle has its own label: \(app.dimensionTexts)")
    }

    // MARK: Picking (Adam: "some edges, when selected, select a different edge")

    /// Along a small rectangle's sides, near the corners too: each tap picks
    /// a side -- not its corner, and not the side whose label is close by.
    func testTapsAlongASmallRectanglePickItsSides() async throws {
        try await draw(.rectangle, at(-50, -25), at(50, 25))
        var lengths: [String: Set<Double>] = ["across": [], "up": []]
        let taps: [(String, CGFloat, CGFloat)] = [
            ("across", -38, -25), ("across", 38, -25), ("across", -38, 25), ("across", 38, 25),
            ("up", -50, -13), ("up", -50, 13), ("up", 50, -13), ("up", 50, 13),
        ]
        for (kind, dx, dy) in taps {
            try await tapClear()
            try await app.tap(at(dx, dy))
            XCTAssertEqual(app.selected, "1 line", "a side at (\(dx), \(dy)), not a corner")
            lengths[kind]?.insert((app.model.dimensionValue * 10).rounded() / 10)
        }
        XCTAssertEqual(lengths["across"]?.count, 1, "the top and bottom taps all picked a side across: \(lengths)")
        XCTAssertEqual(lengths["up"]?.count, 1, "the side taps all picked an upright side: \(lengths)")
        XCTAssertNotEqual(lengths["across"], lengths["up"])
    }

    /// Adam: "drop a rectangle onto a plane, then try to select the top edge
    /// along the x axis -- it selects a different edge." Seen at an angle
    /// (the Home view), every side picks along its length.
    func testEverySideOfARectangleSeenAtAnAnglePicks() async throws {
        try await draw(.rectangle, at(-100, -60), at(100, 60))
        let corners = [at(-100, -60), at(100, -60), at(100, 60), at(-100, 60)].map { app.coordinator.unprojectToSketchPlane(at: $0)! }
        app.model.goHome()
        try await app.settle()
        let long = corners[0].distance(to: corners[1]) // across the screen, from above
        var misses: [String] = []
        for i in 0..<4 {
            let a = corners[i], b = corners[(i + 1) % 4]
            for t in [0.25, 0.5, 0.75] {
                try await app.tap(app.emptySpot())
                try await app.tap(app.screen(sketch: Point2(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)))
                let isLong = i % 2 == 0
                let picked = app.selected == "1 line" && abs(app.model.dimensionValue - (isLong ? long : corners[1].distance(to: corners[2]))) < 0.5
                if !picked { misses.append("side \(i) at \(Int(t * 100))%: \(app.selected ?? "nothing"), \(app.model.dimensionValue)") }
            }
        }
        XCTAssertEqual(misses, [], "taps that didn't pick their side")
    }

    // MARK: Undo (U13)

    /// Adam: "make a box, start a sketch on top, draw, change it, hit undo --
    /// it removes the whole box". In a sketch, Undo is the sketch's own.
    func testUndoInASketchUndoesTheSketchOnly() async throws {
        XCTAssertFalse(app.model.undoAvailable, "nothing drawn yet: nothing to undo in this sketch")
        try await draw(.circle, at(0, 0), at(30, 0))
        XCTAssertFalse(app.dimensionTexts.isEmpty, "a circle")
        app.model.undo()
        try await app.settle()
        XCTAssertTrue(app.dimensionTexts.isEmpty, "the circle is undone")
        XCTAssertTrue(app.model.activeSketchIsPresent, "the sketch is still open")
        app.model.redo()
        try await app.settle()
        XCTAssertFalse(app.dimensionTexts.isEmpty, "and redone")
    }

    // MARK: Text (U13)

    /// Tap with Text armed: a block appears, selected; its words change.
    func testPlaceAndEditText() async throws {
        try await app.use(.text)
        try await app.tap(c)
        XCTAssertEqual(app.model.selectedText?.string, "Text", "the new text is selected")
        XCTAssertEqual(app.selected, "1 text")
        app.model.updateSelectedText { $0.string = "CAD" }
        try await tapClear()
        try await app.tap(at(0, -10)) // the letters (its anchor is its box's bottom side)
        XCTAssertEqual(app.model.selectedText?.string, "CAD", "a tap on the letters selects the text")
        XCTAssertNotNil(app.model.dragHandle(.regionExtrude), "and offers to extrude it")
    }

    /// Round 3 (Adam: "the text 10 mm from an edge"): selected with a line,
    /// a text's distance from the line is a dimension.
    func testTextDistanceFromALine() async throws {
        try await draw(nil, at(-120, -60), at(120, -60))
        try await app.use(.text)
        try await app.tap(at(0, 40))
        try await app.tap(at(-90, -60)) // the line joins the selection
        XCTAssertEqual(app.selected, "1 text, 1 line")
        XCTAssertEqual(app.model.dimensionTitle, "Distance", "a text and a line give a distance")
        app.model.dimensionValue = 10
        app.model.commitDimension()
        try await app.settle()
        XCTAssertTrue(app.dimensionTexts.contains("10.0"), "a dimension label for it: \(app.dimensionTexts)")
    }

    /// With a circle selected, Text sets the text along it -- outside, or
    /// inside -- and Undo takes it away again, leaving the circle.
    func testTextAlongACircle() async throws {
        try await draw(.circle, at(0, 0), at(80, 0))
        try await app.tap(at(0, -80)) // on the circle
        XCTAssertEqual(app.selected, "1 circle")
        XCTAssertTrue(app.offered.contains(.text), "a circle offers Text")
        try await app.use(.text)
        XCTAssertTrue(app.model.selectedTextIsAlongCircle, "text along the circle, selected")
        app.model.updateSelectedText {
            if case .alongCircle(let circle, let angle, _) = $0.placement { $0.placement = .alongCircle(circle, centerAngle: angle, outside: false) }
        }
        try await app.settle()
        XCTAssertNotNil(app.model.selectedText, "still selected after moving inside")
        app.model.undo()
        app.model.undo()
        try await app.settle()
        XCTAssertNil(app.model.selectedText)
        XCTAssertEqual(app.model.activeSketch?.texts.count, 0)
        XCTAssertFalse(app.dimensionTexts.isEmpty, "the circle stays")
    }

    /// A text's box: the bottom and sides pick on the dashes; the letters'
    /// middle is the text.
    func testEverySideOfTheTextsBoxPicks() async throws {
        try await app.use(.text)
        try await app.tap(at(0, 40))
        for (dx, dy) in [(CGFloat(0), CGFloat(42)), (-32, 30), (33, 30), (10, 17)] {
            try await tapClear()
            try await app.tap(at(dx, dy))
            XCTAssertEqual(app.selected, "1 line", "the box's side at (\(dx), \(dy))")
        }
        try await tapClear()
        try await app.tap(at(0, 30))
        XCTAssertEqual(app.selected, "1 text", "the letters' middle is the text")
    }

    /// A text's box side dimensions to a line -- the text moves with it.
    func testTheTextsBoxSideDimensionsToALine() async throws {
        try await draw(nil, at(-150, -80), at(-150, 80))
        try await app.use(.text)
        try await app.tap(at(0, 40))
        try await tapClear()
        try await app.tap(at(-39, 30)) // just left of the letters
        XCTAssertEqual(app.selected, "1 line", "the box's left side")
        try await app.tap(at(-150, 30))
        XCTAssertEqual(app.selected, "2 lines")
        XCTAssertEqual(app.model.dimensionTitle, "Distance", "two parallel lines give a distance")
        app.model.dimensionValue = 3
        app.model.commitDimension()
        try await app.settle()
        // The two are 3 mm apart. (Which of them moved is the solver's
        // choice -- HANDOFF 6.4.4 -- so it's measured, not assumed.)
        let sketch = try XCTUnwrap(app.model.activeSketch), solved = try XCTUnwrap(app.model.solvedSketch)
        let box = try XCTUnwrap(sketch.texts.values.first?.box)
        func x(of line: SketchEntityID) -> Double? {
            guard case .line(let a, _)? = sketch.entities[line] else { return nil }
            return solved.points[a]?.x
        }
        let drawn = try XCTUnwrap(sketch.entities.keys.first { !box.lines.contains($0) })
        XCTAssertEqual(abs(try XCTUnwrap(x(of: box.left)) - (try XCTUnwrap(x(of: drawn)))), 3, accuracy: 1e-6, "3 mm apart")
        // The letters are still a tap away, wherever they went.
        let corners = box.corners.compactMap { solved.points[$0] }
        let middle = Point2(x: corners.map(\.x).reduce(0, +) / 4, y: corners.map(\.y).reduce(0, +) / 4)
        try await tapClear()
        try await app.tap(app.screen(sketch: middle))
        XCTAssertEqual(app.selected, "1 text", "the text, where it sits now")
        XCTAssertEqual(app.constraintTitles.sorted(), ["Distance 3.0", "Vertical"].sorted(),
                       "the line's vertical and the 3 mm -- the box's own aren't listed")
    }

    // MARK: Centre and Line Up (U13 rounds 4-6)

    /// Dragged out round a circle's centre, a rectangle snaps centred on it.
    func testARectangleAutoCentresOnACircle() async throws {
        try await draw(.circle, c, at(130, 0))
        try await draw(.rectangle, at(-60, -40), at(66, 45))
        XCTAssertTrue(app.constraintTitles.contains("Centred"), "held centred on the circle")
    }

    /// Inside another rectangle -- a face's outline -- it centres on that.
    func testARectangleAutoCentresInAnotherRectangle() async throws {
        try await draw(.rectangle, at(-160, -100), at(160, 100))
        try await draw(.rectangle, at(-50, -30), at(56, 35))
        XCTAssertTrue(app.constraintTitles.contains("Centred"), "held centred in the big one")
    }

    /// Off to one side, nothing to centre on: a plain rectangle.
    func testARectangleAwayFromAnyCentreIsPlain() async throws {
        try await draw(.circle, c, at(50, 0))
        try await draw(.rectangle, at(80, -40), at(200, 40))
        XCTAssertFalse(app.constraintTitles.contains("Centred"))
    }

    /// Rectangle, Centre form, dragged out from a circle's centre: held centred.
    func testARectangleFromACircleCentreStaysCentred() async throws {
        try await draw(.circle, c, at(110, 0))
        try await app.use(.rectangle)
        app.model.rectangleFromCentre = true
        try await draw(nil, c, at(50, 30))
        XCTAssertTrue(app.constraintTitles.contains("Centred"), "held on the circle's centre")
    }

    /// A rectangle drawn off to the side, then the shape and a circle
    /// selected: Centre puts the rectangle over the circle's centre.
    func testCentreARectangleOnACircle() async throws {
        try await draw(.circle, c, at(150, 0))
        try await draw(.rectangle, at(20, 10), at(120, 80))
        try await app.tap(at(70, 45))  // inside the rectangle: the shape
        try await app.tap(at(-150, 0)) // on the circle
        XCTAssertEqual(app.selected, "1 shape, 1 circle")
        XCTAssertTrue(app.offered.contains(.centre), "a shape and a circle offer Centre")
        try await app.use(.centre)
        try await tapClear()
        try await app.tap(at(-25, -15)) // inside the centred rectangle, clear of the centre point
        XCTAssertEqual(app.selected, "1 shape", "the rectangle now sits over the circle's centre")
        XCTAssertTrue(app.constraintTitles.contains("Centred"))
    }

    /// Round 6 (Adam: "text 15mm above the rectangle -- line it up with it
    /// but not centred on it"): text, then the rectangle, Line Up Vertically.
    func testLineTextUpAboveACentredRectangle() async throws {
        try await app.use(.text)
        try await app.tap(at(45, -60))
        try await tapClear()
        try await draw(.circle, c, at(110, 0))
        try await draw(.rectangle, at(20, 20), at(80, 60))
        try await app.tap(at(50, 40))
        try await app.tap(at(0, -110))
        try await app.use(.centre)
        try await app.tap(app.emptySpot())
        try await app.tap(at(45, -70)) // the letters, above the baseline
        try await app.tap(at(-20, 15)) // then the rectangle
        XCTAssertTrue(app.offered.contains(.lineUpVertical), "text and a shape offer Line Up Vertically")
        try await app.use(.lineUpVertical)
        XCTAssertNil(app.model.sketchErrorMessage)
        try await app.tap(app.emptySpot())
        try await app.tap(at(0, -70)) // where the text is now: straight above the centre
        XCTAssertNotNil(app.model.selectedText, "the text moved over, still above -- and a tap on its letters is the text, not the middle point Line Up made")
        XCTAssertTrue(app.constraintTitles.contains("Lined up vertically"))
        XCTAssertTrue(app.constraintTitles.contains("Centred"), "the rectangle stays centred")
    }

    /// Round 6 (Adam: "a point I line up with something, then line something
    /// else up with it"): a point level with a circle's centre, then a
    /// rectangle centred on the point.
    func testAPointLinedUpThenARectangleCentredOnIt() async throws {
        try await draw(.circle, c, at(60, 0))
        try await app.use(.point)
        try await app.tap(at(160, 50))
        try await app.use(.point) // the pen down
        try await app.tap(app.emptySpot())
        try await app.tap(at(160, 50)) // the point
        try await app.tap(at(0, -60))  // then the circle
        try await app.use(.lineUpHorizontal)
        try await app.tap(app.emptySpot())
        try await draw(.rectangle, at(120, -100), at(180, -60))
        try await app.tap(at(150, -80)) // inside it
        try await app.tap(at(160, 0))   // the point, moved level with the centre
        XCTAssertTrue(app.offered.contains(.centre), "a shape and the point offer Centre")
        try await app.use(.centre)
        XCTAssertNil(app.model.sketchErrorMessage)
        XCTAssertTrue(app.constraintTitles.contains("Lined up horizontally"))
        XCTAssertTrue(app.constraintTitles.contains("Centred"))
    }

    /// HANDOFF 6.6.12: the Slot pen draws a rounded slot, one shape, that
    /// extrudes -- two flat sides, two round ends.
    func testASlot() async throws {
        try await app.use(.slot)
        app.model.slotWidth = 8
        try await draw(nil, at(-60, 0), at(60, 0))
        XCTAssertEqual(app.model.regionCount, 1)
        try await app.tap(c)
        XCTAssertNotNil(app.model.selectedRegion)
        app.model.extrudeSelectedRegion()
        try await app.settle()
        let shape = try XCTUnwrap(app.model.bodies.first.flatMap { app.model.evaluatedShapes[$0.head] })
        XCTAssertEqual(shape.faceCount, 6, "top, bottom, two sides, two round ends")
    }

    // MARK: Holes (HANDOFF 6.6.1)

    /// A circle drawn inside a rectangle: a tap between them picks the plate,
    /// outlined with its hole, and it extrudes with the hole through it.
    func testARectangleWithACircleInItExtrudesAsAPlateWithAHole() async throws {
        try await draw(.rectangle, at(-100, -60), at(100, 60))
        try await draw(.circle, c, at(30, 0))
        try await app.tap(at(-80, -45)) // between them
        XCTAssertNotNil(app.model.selectedRegion)
        XCTAssertEqual(app.model.sketchSelectionOutlines.count, 2, "the plate's outline and its hole's")
        app.model.extrudeSelectedRegion()
        try await app.settle()
        let head = try XCTUnwrap(app.model.bodies.first?.head)
        let shape = try XCTUnwrap(app.model.evaluatedShapes[head])
        XCTAssertEqual(shape.faceCount, 7, "a plate's six faces and the hole's wall")
    }

    // MARK: Labels

    /// ROADMAP.md Phase 6l: "if I draw a small circle the UI radius overlaps
    /// the entire thing" -- the label sits outside the circle.
    func testSmallCircleRadiusLabelSitsOutsideTheCircle() async throws {
        let radius: CGFloat = 14
        try await draw(.circle, c, at(radius, 0))
        let label = try XCTUnwrap(app.model.sketchDimensionLabels.first { $0.text.hasPrefix("R") })
        let p = app.renderer.project(label.worldPosition, viewSize: app.size)!
        // The pill is about 12 pt tall: its middle must be at least that far clear.
        XCTAssertGreaterThan(hypot(p.x - c.x, p.y - c.y), radius + 10, "label at \(p), circle radius \(radius)")
    }
}

/// HANDOFF 6.3: a dragged corner keeps its rectangle together mid-drag.
@MainActor
final class SketchDragTests: XCTestCase {
    func testADraggedCornerKeepsTheRectangleTogether() async throws {
        let app = try await launchApp(preset: .fingerOnly)
        try await app.sketchOnGround()
        let c = app.centre
        try await app.use(.rectangle)
        try await app.drag(from: CGPoint(x: c.x - 60, y: c.y - 40), to: CGPoint(x: c.x + 60, y: c.y + 40))
        XCTAssertEqual(app.model.toolMode, .none, "the rectangle pen put itself down: a corner can be grabbed")
        let corner = CGPoint(x: c.x + 60, y: c.y + 40)
        let datum = try XCTUnwrap(app.model.sketchDatum)
        // Mid-drag: what's drawn is still a rectangle, the corner where the finger is.
        app.coordinator.sketchTouchBegan(at: corner, in: app.view)
        for i in 1...6 { app.coordinator.sketchTouchMoved(at: CGPoint(x: corner.x + CGFloat(i) * 6, y: corner.y + CGFloat(i) * 4), in: app.view) }
        let finger = app.coordinator.unprojectToSketchPlane(at: CGPoint(x: corner.x + 36, y: corner.y + 24))!
        let sides = app.model.sketchPolylines.filter { $0.count == 2 }.map { $0.map { datum.localCoordinates(of: Point3(x: Double($0.x), y: Double($0.y), z: Double($0.z))) } }
        XCTAssertEqual(sides.count, 4, "four sides drawn")
        for side in sides {
            XCTAssertTrue(abs(side[0].x - side[1].x) < 1e-3 || abs(side[0].y - side[1].y) < 1e-3, "square sides mid-drag: \(side)")
        }
        let ends = sides.flatMap { $0 }
        XCTAssertTrue(ends.contains { $0.distance(to: finger) < 1e-3 }, "a corner under the finger")
        for end in ends {
            XCTAssertEqual(ends.filter { $0.distance(to: end) < 1e-3 }.count, 2, "every corner joins two sides")
        }
        app.coordinator.sketchTouchEnded(at: CGPoint(x: corner.x + 36, y: corner.y + 24), in: app.view)
        try await app.settle()
        let solved = try XCTUnwrap(app.model.solvedSketch)
        XCTAssertTrue(solved.points.values.contains { $0.distance(to: finger) < 1e-3 }, "released where it was dragged")
    }
}
