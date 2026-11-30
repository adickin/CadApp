import XCTest
@testable import CadKernel

/// Adam: "for the text, drawing a box around it -- then I can select which
/// line I want to set a constraint on: the left letter 3 mm from the left
/// side of a box."
final class SketchTextBoxTests: XCTestCase {
    private func sketchWithText(_ string: String = "HELLO", at: Point2 = Point2(x: 20, y: 10), angle: Double = 0)
        -> (Sketch, SketchTextID, SketchPointID) {
        var sketch = Sketch(datum: BuiltInDatum.worldXY)
        let anchor = sketch.addPoint(at)
        let id = SketchTextID()
        sketch.texts[id] = SketchText(string: string, height: 10, placement: .atPoint(anchor, angle: angle))
        sketch.fitTextBox(id)
        return (sketch, id, anchor)
    }

    private func ink(_ sketch: Sketch, _ id: SketchTextID, _ solved: SolvedSketch) -> (min: Point2, max: Point2) {
        let text = sketch.texts[id]!
        let all = TextOutline.contours(of: text, frame: TextOutline.frame(for: text, in: sketch, solved: solved)).flatMap { $0 }
        return (Point2(x: all.map(\.x).min()!, y: all.map(\.y).min()!), Point2(x: all.map(\.x).max()!, y: all.map(\.y).max()!))
    }

    private func corner(_ sketch: Sketch, _ id: SketchTextID, _ solved: SolvedSketch, _ i: Int) -> Point2 {
        solved.points[sketch.texts[id]!.box!.corners[i]]!
    }

    func testTheBoxIsTightRoundTheLetters() throws {
        let (sketch, id, _) = sketchWithText()
        let box = try XCTUnwrap(sketch.texts[id]?.box)
        XCTAssertEqual(box.lines.count, 4)
        XCTAssertTrue(sketch.construction.isSuperset(of: box.lines), "construction: no shape of its own")
        let solved = try SketchSolver.solve(sketch)
        let b = ink(sketch, id, solved)
        XCTAssertEqual(corner(sketch, id, solved, 0).x, b.min.x, accuracy: 0.01)
        XCTAssertEqual(corner(sketch, id, solved, 0).y, b.min.y, accuracy: 0.01)
        XCTAssertEqual(corner(sketch, id, solved, 2).x, b.max.x, accuracy: 0.01)
        XCTAssertEqual(corner(sketch, id, solved, 2).y, b.max.y, accuracy: 0.01)
        XCTAssertTrue(((try? SketchProfileBuilder.buildRegions(sketch: sketch, solved: solved)) ?? []).isEmpty, "the box isn't a region")
    }

    /// The left letter 3 mm from the left side of a rectangle.
    func testTheBoxSideDimensionsToALineAndTheTextFollows() throws {
        var (sketch, id, _) = sketchWithText()
        let edges = SketchConstructionHelpers.rectangle(in: &sketch, corner: Point2(x: -10, y: -10), width: 80, height: 40)
        let rectangleLeft = edges[3]
        let boxLeft = try XCTUnwrap(sketch.texts[id]?.box?.left)
        guard case .line(let p1, _)? = sketch.entities[boxLeft] else { return XCTFail() }
        sketch.addConstraint(.pointLineDistance(.point(p1), rectangleLeft, 3))
        let solved = try SketchSolver.solve(sketch)
        guard case .line(let r1, _)? = sketch.entities[rectangleLeft] else { return XCTFail() }
        let b = ink(sketch, id, solved)
        XCTAssertEqual(b.min.x - solved.points[r1]!.x, 3, accuracy: 0.01, "the H's left edge is 3 mm in")
    }

    /// New words refit the box but keep its lines -- and what's tied to them.
    func testChangingTheWordsKeepsTheBoxAndItsDimensions() throws {
        var (sketch, id, _) = sketchWithText("HI")
        let before = try XCTUnwrap(sketch.texts[id]?.box)
        let edge = SketchConstructionHelpers.rectangle(in: &sketch, corner: Point2(x: -10, y: -10), width: 80, height: 40)[3]
        guard case .line(let p1, _)? = sketch.entities[before.left] else { return XCTFail() }
        let tie = sketch.addConstraint(.pointLineDistance(.point(p1), edge, 3))
        let narrow = try SketchSolver.solve(sketch)
        let narrowWidth = corner(sketch, id, narrow, 1).x - corner(sketch, id, narrow, 0).x

        sketch.texts[id]?.string = "HELLO THERE"
        sketch.fitTextBox(id, solved: narrow)
        XCTAssertEqual(sketch.texts[id]?.box?.lines, before.lines)
        XCTAssertNotNil(sketch.constraints[tie])
        let wide = try SketchSolver.solve(sketch)
        XCTAssertGreaterThan(corner(sketch, id, wide, 1).x - corner(sketch, id, wide, 0).x, narrowWidth * 2)
        guard case .line(let r1, _)? = sketch.entities[edge] else { return XCTFail() }
        XCTAssertEqual(ink(sketch, id, wide).min.x - wide.points[r1]!.x, 3, accuracy: 0.01, "still 3 mm in")
    }

    func testTurnedTextHasAnUprightBox() throws {
        let (sketch, id, _) = sketchWithText(angle: .pi / 2)
        let solved = try SketchSolver.solve(sketch)
        let a = corner(sketch, id, solved, 0), b = corner(sketch, id, solved, 1)
        XCTAssertEqual(a.x, b.x, accuracy: 1e-6, "its bottom runs up the page")
        XCTAssertGreaterThan(b.y, a.y)
        guard case .line(_, let angle)? = TextOutline.frame(for: sketch.texts[id]!, in: sketch, solved: solved) else { return XCTFail() }
        XCTAssertEqual(angle, .pi / 2, accuracy: 1e-6)
    }

    func testRemovingTheTextTakesItsBoxAndWhatWasTiedToIt() throws {
        var (sketch, id, _) = sketchWithText()
        let edge = SketchConstructionHelpers.rectangle(in: &sketch, corner: Point2(x: -10, y: -10), width: 80, height: 40)[3]
        let box = try XCTUnwrap(sketch.texts[id]?.box)
        guard case .line(let p1, _)? = sketch.entities[box.left] else { return XCTFail() }
        let tie = sketch.addConstraint(.pointLineDistance(.point(p1), edge, 3))
        sketch.removeText(id)
        XCTAssertNil(sketch.texts[id])
        XCTAssertTrue(Set(box.lines).isDisjoint(with: sketch.entities.keys))
        XCTAssertTrue(Set(box.corners).isDisjoint(with: sketch.points.keys))
        XCTAssertNil(sketch.constraints[tie])
        XCTAssertEqual(sketch.entities.count, 4, "the rectangle stays")
        XCTAssertEqual(sketch.points.count, 4, "and only its corners are left")
        XCTAssertEqual(sketch.constraints.count, 4)
    }

    /// Something that takes one side (Trim) takes the whole box, not the text.
    func testABoxMissingASideIsDropped() throws {
        var (sketch, id, anchor) = sketchWithText()
        let box = try XCTUnwrap(sketch.texts[id]?.box)
        sketch.removeEntities([box.top])
        XCTAssertNotNil(sketch.texts[id])
        XCTAssertNil(sketch.texts[id]?.box)
        XCTAssertTrue(Set(box.lines).isDisjoint(with: sketch.entities.keys))
        XCTAssertTrue(sketch.constraints.isEmpty)
        XCTAssertNotNil(sketch.points[anchor], "the text keeps its point")
        _ = try SketchSolver.solve(sketch)
    }

    func testTheBoxSurvivesSavingAndOldTextHasNone() throws {
        let (sketch, id, _) = sketchWithText()
        let again = try JSONDecoder().decode(Sketch.self, from: JSONEncoder().encode(sketch))
        XCTAssertEqual(again.texts[id]?.box, sketch.texts[id]?.box)
        var old = sketch
        old.texts[id]?.box = nil
        let json = try JSONEncoder().encode(old)
        XCTAssertFalse(String(decoding: json, as: UTF8.self).contains("\"box\""))
        XCTAssertNil(try JSONDecoder().decode(Sketch.self, from: json).texts[id]?.box)
    }

    func testTheBoxsOwnConstraintsAreNotDrawn() throws {
        let (sketch, _, _) = sketchWithText()
        let solved = try SketchSolver.solve(sketch)
        XCTAssertTrue(ConstraintGlyphs.glyphs(in: sketch, solved: solved, offset: 1).isEmpty)
    }
}
